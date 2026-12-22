#!/usr/bin/env bash
# Repeatable minimum-spec frame-time probe.
#
# Captures FPS and frame-time percentiles for a fixed benchmark route together
# with CPU/GPU/driver/build metadata. This is evidence capture, not a gate: it
# does not change route or benchmark semantics and it never invents hardware
# values. Missing GPU fields are written as null.
#
#   ./scripts/frame_probe.sh --route benchmarks/routes/phase0_city_late.json \
#       --seconds 60 --runs 3 --out benchmarks/results/frame_probe/late.json
#
#   ./scripts/frame_probe.sh --smoke
#   ./scripts/frame_probe.sh --json --smoke
#   ./scripts/frame_probe.sh --self-test
#
# A real minimum-spec result needs the actual target hardware and a display.
# A headless run validates the route and report path only; its frame times are
# not representative of rendering performance.
#
# Default text output is unchanged: per-run progress on stderr and the final
# `FRAME_PROBE status=ok ...` marker on stdout. `--json` prints exactly one
# compact, key-sorted JSON object on stdout instead (the marker moves to
# stderr; Godot's own output already goes to per-run logs):
#
#   {"duration":60,
#    "per_run":[{"fps_avg":60.0,"fps_low_1pct":55.0,"frames":60,
#                "frametime_ms_max":40.0,"frametime_ms_min":10.0,
#                "frametime_ms_p50":16.0,"frametime_ms_p95":16.6,
#                "frametime_ms_p99":18.0,"run":1}],
#    "results":{"fps_avg":60.0,"fps_low_1pct":55.0,"fps_min":60.0,
#               "frames":60,"frametime_ms_p50":16.0,"frametime_ms_p95":16.6,
#               "frametime_ms_p99":18.0,"hitches_16ms":0,"hitches_33ms":0},
#    "route":"phase0_city_late.json","runs":1,"status":"ok"}
#
# (shown wrapped; the real output is one line). `results` holds the same
# median/min values as the text results table, and `per_run` one entry per run
# with the text per-run metrics. `route` is the route base name. No timestamps
# or absolute paths are included. The JSON report and Markdown summary are
# still written.
#
# Strict CLI: --json takes no value and may be given once; unknown flags and
# extra positionals exit 2 with one bounded stderr line. When an exact --json
# was supplied, usage/validation errors also print one bounded
# {"code":"frame_probe.usage","error":"...","status":"error"} object. A failed
# Godot run prints {"code":"godot_failed",...,"run":<n>,"runs":<n>} and exits
# with Godot's status; a malformed run report exits 1 after
# {"code":"frame_probe.invalid_report","error":"...","status":"error"}.
#
# --self-test runs deterministic cases against a fake Godot in a temp
# directory (a normal run in text and JSON mode, median math, repeated-run
# determinism, a malformed sample, a non-zero Godot exit, missing Godot, and
# strict flags) without launching real Godot or writing the repository; on
# success it prints
#   FRAME_PROBE_JSON_SELFTEST cases=<n> status=ok
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
GODOT_BIN="${GODOT:-godot}"
ROUTE="$ROOT/benchmarks/routes/phase0_city_late.json"
SECONDS_TO_RUN=60
RUNS=3
OUT=""
SMOKE=0
FORCE_HEADLESS=0
CITY_TIER=""
VOXEL_INSTANCES="${VOXEL_INSTANCES:-}"
WARMUP=""
JSON=0
SELF_TEST=0
ARG_COUNT=$#

usage() {
	cat <<'USAGE'
Usage: scripts/frame_probe.sh [options]

  --route <path>        Benchmark route (default: benchmarks/routes/phase0_city_late.json)
  --seconds <n>         Measured seconds per run (default: 60)
  --runs <n>            Number of runs (default: 3)
  --out <path>          JSON report path (default: benchmarks/results/frame_probe/frame_probe_<utc>.json)
  --warmup <n>          Warm-up seconds (default: the route's warmup_seconds)
  --city-tier <tier>    Force early|mid|late for a city route (default: inferred from the filename)
  --voxel-instances <n> Voxel-instance count for a phase0_voxel_* route (default: $VOXEL_INSTANCES)
  --headless            Force the headless display driver (not representative)
  --smoke               3 seconds, one run, headless, validates and exits 0
  --json                Print one compact JSON summary instead of the text marker
  --self-test           Run the deterministic JSON contract self-test
  -h, --help            Show this help

Environment:
  GODOT                 Godot binary (default: godot)
  VOXEL_INSTANCES       Voxel count for a phase0_voxel_* route
  GODOT_TIMEOUT         Per-run timeout in seconds
  TMPDIR                Scratch directory
  FRAME_PROBE_SKIP_BUILD=1  Reuse the existing godot/bin extension build
USAGE
}

fail() {
	echo "frame_probe: $*" >&2
	exit 2
}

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
import json
import os

message = " ".join(os.environ["JSON_MESSAGE"].split())
if len(message) > 240:
    message = message[:237] + "..."
print(json.dumps(
    {
        "code": os.environ["JSON_CODE"],
        "error": message,
        "status": "error",
    },
    sort_keys=True,
    separators=(",", ":"),
    ensure_ascii=True,
))
PY
}

# One bounded error object for a failed Godot run.
emit_godot_error() {
	local run="$1" message="$2"
	JSON_RUN="$run" JSON_RUNS="$RUNS" JSON_MESSAGE="$message" python3 - <<'PY'
import json
import os

message = " ".join(os.environ["JSON_MESSAGE"].split())
if len(message) > 240:
    message = message[:237] + "..."
print(json.dumps(
    {
        "code": "godot_failed",
        "error": message,
        "run": int(os.environ["JSON_RUN"]),
        "runs": int(os.environ["JSON_RUNS"]),
        "status": "error",
    },
    sort_keys=True,
    separators=(",", ":"),
    ensure_ascii=True,
))
PY
}

# A --json was requested somewhere on the command line, so strict-CLI and
# validation failures still emit the machine-readable error object.
JSON_HINT=0
for arg in "$@"; do
	if [[ "$arg" == "--json" ]]; then
		JSON_HINT=1
	fi
done

cli_error() {
	local message
	message="$(bounded "$1" 240)"
	echo "frame_probe: $message" >&2
	if (( JSON_HINT )); then
		emit_error_json frame_probe.usage "$message"
	fi
	exit 2
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--route)
			[[ $# -ge 2 ]] || cli_error "--route needs a path"
			ROUTE="$2"
			shift 2
			;;
		--seconds)
			[[ $# -ge 2 ]] || cli_error "--seconds needs a value"
			SECONDS_TO_RUN="$2"
			shift 2
			;;
		--runs)
			[[ $# -ge 2 ]] || cli_error "--runs needs a value"
			RUNS="$2"
			shift 2
			;;
		--out)
			[[ $# -ge 2 ]] || cli_error "--out needs a path"
			OUT="$2"
			shift 2
			;;
		--warmup)
			[[ $# -ge 2 ]] || cli_error "--warmup needs a value"
			WARMUP="$2"
			shift 2
			;;
		--city-tier)
			[[ $# -ge 2 ]] || cli_error "--city-tier needs a value"
			CITY_TIER="$2"
			shift 2
			;;
		--voxel-instances)
			[[ $# -ge 2 ]] || cli_error "--voxel-instances needs a value"
			VOXEL_INSTANCES="$2"
			shift 2
			;;
		--headless)
			FORCE_HEADLESS=1
			shift
			;;
		--smoke)
			SMOKE=1
			SECONDS_TO_RUN=3
			RUNS=1
			FORCE_HEADLESS=1
			shift
			;;
		--json)
			if (( JSON )); then
				cli_error "duplicate --json"
			fi
			JSON=1
			shift
			;;
		--json=*)
			cli_error "--json does not take a value"
			;;
		--self-test)
			if (( SELF_TEST )); then
				cli_error "duplicate --self-test"
			fi
			SELF_TEST=1
			shift
			;;
		--self-test=*)
			cli_error "--self-test does not take a value"
			;;
		-h|--help)
			usage
			exit 0
			;;
		-*)
			cli_error "unknown argument '$1' (try --help)"
			;;
		*)
			cli_error "unexpected positional argument '$1' (try --help)"
			;;
	esac
done

[[ "$SECONDS_TO_RUN" =~ ^[1-9][0-9]*$ ]] || cli_error "--seconds must be a positive integer (got '$SECONDS_TO_RUN')"
[[ "$RUNS" =~ ^[1-9][0-9]*$ ]] || cli_error "--runs must be a positive integer (got '$RUNS')"
if [[ -n "$WARMUP" ]]; then
	[[ "$WARMUP" =~ ^[0-9]+$ ]] || cli_error "--warmup must be a non-negative integer (got '$WARMUP')"
fi

# --- self-test -------------------------------------------------------------

self_test() {
	local tmp
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-frame-probe-selftest.XXXXXX")"
	SELFTEST_DIR="$tmp"
	trap 'rm -rf "${SELFTEST_DIR:-}"' EXIT

	local fake_dir="$tmp/bin" route="$tmp/phase0_city_late.json"
	local fake="$fake_dir/godot"
	mkdir -p "$fake_dir" "$tmp/out"
	printf '{}\n' > "$route"

	cat > "$fake" <<'FAKE'
#!/usr/bin/env bash
# Deterministic fake Godot for frame_probe.sh --self-test: answer the import
# step, and write a fixture frame-probe run report when --output is requested.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out=""
for ((i = 1; i <= $#; i++)); do
	case "${!i}" in
		--import) exit 0 ;;
		--output)
			j=$((i + 1))
			out="${!j}"
			;;
	esac
done
[[ -n "$out" ]] || exit 0
if [[ "${FAKE_GODOT_FAIL:-0}" != "0" ]]; then
	echo "fake godot: injected failure" >&2
	exit "${FAKE_GODOT_FAIL}"
fi
n=$(( $(cat "$here/count" 2>/dev/null || echo 0) + 1 ))
printf '%s\n' "$n" > "$here/count"
case "${FAKE_GODOT_MODE:-ok}" in
	ok)
		python3 - "$out" "$n" <<'PY'
import json
import sys

n = int(sys.argv[2])
odd = n % 2 == 1
record = {
    "results": {
        "fps_avg": 60.0 if odd else 30.0,
        "fps_low_1pct": 55.0 if odd else 25.0,
        "frametime_ms_median": 16.0 if odd else 32.0,
        "frametime_ms_p95": 16.0 if odd else 32.0,
        "frametime_ms_p99": 18.0 if odd else 36.0,
        "frametime_ms_min": 10.0 if odd else 20.0,
        "frametime_ms_max": 40.0 if odd else 80.0,
        "hitches_16ms": 1 if odd else 3,
        "hitches_33ms": 0,
    },
    "frames": 60 if odd else 30,
    "headless": True,
    "route": "phase0_city_late",
    "warmup_s": 1,
}
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(record, handle)
PY
		;;
	malformed)
		printf '{not json\n' > "$out"
		;;
	missing-keys)
		printf '{"results":{"fps_avg":60.0},"frames":10}\n' > "$out"
		;;
esac
FAKE
	chmod +x "$fake"

	local out err rc cases=0
	local probe_godot="$fake" fake_mode="ok" fake_fail="0"

	fail_case() {
		echo "FRAME_PROBE_JSON_SELFTEST case=$1 status=fail reason=$(bounded "$2" 240)" >&2
		exit 1
	}
	expect_rc() {
		local label="$1" want="$2" got="$3"
		[[ "$got" -eq "$want" ]] || fail_case "$label" "expected exit $want, got $got"
	}
	reset_fake() {
		rm -f "$fake_dir/count"
	}
	run_probe() {
		rc=0
		out="$(GODOT="$probe_godot" FRAME_PROBE_SKIP_BUILD=1 TMPDIR="$tmp" \
			DISPLAY= WAYLAND_DISPLAY= IMPORT_TIMEOUT=5 \
			FAKE_GODOT_MODE="$fake_mode" FAKE_GODOT_FAIL="$fake_fail" \
			"$SELF" "$@" 2>"$tmp/err")" || rc=$?
		err="$(cat "$tmp/err")"
	}
	expect_one_line() {
		local label="$1"
		[[ -n "$out" ]] || fail_case "$label" "one JSON object: empty stdout"
		[[ "$out" != *$'\n'* ]] || fail_case "$label" "one JSON object: multiple lines"
	}
	expect_usage() {
		local label="$1"
		shift
		run_probe "$@"
		expect_rc "$label" 2 "$rc"
		[[ -n "$err" ]] || fail_case "$label" "bounded stderr: empty"
		(( ${#err} <= 400 )) || fail_case "$label" "bounded stderr: ${#err} bytes"
		[[ "$err" != *$'\n'* ]] || fail_case "$label" "single-line stderr: $err"
		cases=$((cases + 1))
	}

	# 1. Default text mode is unchanged: the marker is the only stdout line,
	# and the report plus Markdown summary are still written.
	reset_fake
	run_probe --route "$route" --seconds 1 --runs 1 --out "$tmp/out/text.json"
	expect_rc text-ok-exit 0 "$rc"
	[[ "$out" == "FRAME_PROBE status=ok fps=60.0 p95_ms=16.00 mode=headless runs=1 report=$tmp/out/text.json" ]] ||
		fail_case text-ok "marker" "$out"
	[[ -s "$tmp/out/text.json" && -s "$tmp/out/text.md" ]] ||
		fail_case text-ok "report files" "missing"
	cases=$((cases + 1))

	# 2. --json: one canonical object, route reduced to a base name, no
	# timestamp or temp path, and the marker moved to stderr.
	reset_fake
	run_probe --json --route "$route" --seconds 1 --runs 1 --out "$tmp/out/json.json"
	expect_rc json-ok-exit 0 "$rc"
	expect_one_line json-ok
	[[ "$err" == *"FRAME_PROBE status=ok "* ]] || fail_case json-ok "marker on stderr" "$err"
	python3 - "$out" "$tmp" <<'PY' || fail_case json-ok "json contract" "$out"
import json
import sys

raw, tmp = sys.argv[1], sys.argv[2]
doc = json.loads(raw)
assert raw == json.dumps(doc, sort_keys=True, separators=(",", ":"), ensure_ascii=True), "not canonical"
assert set(doc) == {"duration", "per_run", "results", "route", "runs", "status"}, sorted(doc)
assert doc["status"] == "ok", doc
assert doc["route"] == "phase0_city_late.json", doc["route"]
assert doc["runs"] == 1 and doc["duration"] == 1, doc
assert "generated_at" not in raw and tmp not in raw, "volatile field"
results = doc["results"]
assert results["fps_avg"] == 60.0 and results["fps_min"] == 60.0, results
assert results["fps_low_1pct"] == 55.0, results
assert results["frametime_ms_p50"] == 16.0 and results["frametime_ms_p95"] == 16.0, results
assert results["frametime_ms_p99"] == 18.0, results
assert results["hitches_16ms"] == 1 and results["hitches_33ms"] == 0, results
assert results["frames"] == 60, results
assert [row["run"] for row in doc["per_run"]] == [1], doc["per_run"]
row = doc["per_run"][0]
assert row["fps_avg"] == 60.0 and row["frames"] == 60, row
assert row["frametime_ms_min"] == 10.0 and row["frametime_ms_max"] == 40.0, row
PY
	cases=$((cases + 1))

	# 3. Two runs: the summary keeps the medians and the worst-run FPS.
	reset_fake
	run_probe --json --route "$route" --seconds 1 --runs 2 --out "$tmp/out/json2.json"
	expect_rc json-median-exit 0 "$rc"
	expect_one_line json-median
	python3 - "$out" <<'PY' || fail_case json-median "median contract" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
results = doc["results"]
assert doc["runs"] == 2, doc["runs"]
assert results["fps_avg"] == 45.0, results["fps_avg"]
assert results["fps_min"] == 30.0, results["fps_min"]
assert results["fps_low_1pct"] == 40.0, results["fps_low_1pct"]
assert results["frametime_ms_p50"] == 24.0 and results["frametime_ms_p95"] == 24.0, results
assert results["frametime_ms_p99"] == 27.0, results
assert results["hitches_16ms"] == 2.0, results
assert results["frames"] == 45, results
assert [row["fps_avg"] for row in doc["per_run"]] == [60.0, 30.0], doc["per_run"]
PY
	cases=$((cases + 1))

	# 4. The JSON object is byte-identical across repeated runs.
	reset_fake
	run_probe --json --route "$route" --seconds 1 --runs 1 --out "$tmp/out/repeat1.json"
	expect_rc json-repeat-first 0 "$rc"
	local first_json="$out"
	reset_fake
	run_probe --json --route "$route" --seconds 1 --runs 1 --out "$tmp/out/repeat2.json"
	expect_rc json-repeat-second 0 "$rc"
	[[ "$out" == "$first_json" ]] || fail_case json-repeat "identical repeated JSON" "$out"
	cases=$((cases + 1))

	# 5. A malformed sample: exit 1, one bounded error object, no success
	# marker, and no report written.
	reset_fake
	fake_mode="malformed"
	run_probe --json --route "$route" --seconds 1 --runs 1 --out "$tmp/out/malformed.json"
	expect_rc malformed-exit 1 "$rc"
	expect_one_line malformed
	[[ "$err" == *"cannot read"* ]] || fail_case malformed "stderr" "$err"
	[[ ! -f "$tmp/out/malformed.json" ]] || fail_case malformed "no report" "written"
	python3 - "$out" "$tmp" <<'PY' || fail_case malformed "error contract" "$out"
import json
import sys

raw, tmp = sys.argv[1], sys.argv[2]
doc = json.loads(raw)
assert set(doc) == {"code", "error", "status"}, sorted(doc)
assert doc["status"] == "error" and doc["code"] == "frame_probe.invalid_report", doc
assert "run_1.json" in doc["error"], doc["error"]
assert tmp not in raw, "absolute path leaked"
assert len(doc["error"]) <= 240, len(doc["error"])
PY
	fake_mode="ok"
	cases=$((cases + 1))

	# 5b. A sample with missing results keys is rejected the same way.
	reset_fake
	fake_mode="missing-keys"
	run_probe --json --route "$route" --seconds 1 --runs 1 --out "$tmp/out/missing-keys.json"
	expect_rc missing-keys-exit 1 "$rc"
	expect_one_line missing-keys
	[[ "$err" == *"missing results keys"* ]] || fail_case missing-keys "stderr" "$err"
	python3 - "$out" <<'PY' || fail_case missing-keys "error contract" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc["status"] == "error" and doc["code"] == "frame_probe.invalid_report", doc
assert "missing results keys" in doc["error"], doc
PY
	fake_mode="ok"
	cases=$((cases + 1))

	# 6. A non-zero Godot exit propagates with one error object in JSON mode.
	reset_fake
	fake_fail="7"
	run_probe --json --route "$route" --seconds 1 --runs 1 --out "$tmp/out/fail.json"
	expect_rc godot-failure-exit 7 "$rc"
	expect_one_line godot-failure
	[[ "$err" == *"run 1 failed or timed out"* ]] || fail_case godot-failure "stderr" "$err"
	python3 - "$out" <<'PY' || fail_case godot-failure "error contract" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc["status"] == "error" and doc["code"] == "godot_failed", doc
assert doc["run"] == 1 and doc["runs"] == 1, doc
assert "failed or timed out" in doc["error"], doc
assert len(doc["error"]) <= 240, doc
PY
	fake_fail="0"
	cases=$((cases + 1))

	# 7. Missing Godot: the import failure keeps exit 1 and reports one
	# bounded error object in JSON mode.
	reset_fake
	probe_godot="$tmp/bin/missing-godot"
	run_probe --json --route "$route" --seconds 1 --runs 1 --out "$tmp/out/missing.json"
	expect_rc godot-missing-exit 1 "$rc"
	expect_one_line godot-missing
	[[ "$err" == *"Godot import failed"* ]] || fail_case godot-missing "stderr" "$err"
	python3 - "$out" <<'PY' || fail_case godot-missing "error contract" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc == {
    "code": "frame_probe.import_failed",
    "error": "Godot import failed (check GODOT)",
    "status": "error",
}, doc
PY
	probe_godot="$fake"
	cases=$((cases + 1))

	# 8. Strict flags: exit 2, one bounded stderr line; an exact --json also
	# yields the bounded error object.
	expect_usage args-duplicate --json --json --route "$route"
	python3 - "$out" <<'PY' || fail_case args-duplicate "duplicate object" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc == {"code": "frame_probe.usage", "error": "duplicate --json", "status": "error"}, doc
PY
	expect_usage args-json-value --json=1 --route "$route"
	[[ -z "$out" ]] || fail_case args-json-value "empty stdout" "$out"
	expect_usage args-unknown --bogus
	expect_usage args-unknown-json --json --bogus
	python3 - "$out" <<'PY' || fail_case args-unknown-json "unknown object" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc["code"] == "frame_probe.usage" and doc["status"] == "error", doc
assert "unknown argument '--bogus'" in doc["error"], doc
PY
	expect_usage args-positional --json extra
	python3 - "$out" <<'PY' || fail_case args-positional "positional object" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc["code"] == "frame_probe.usage", doc
assert "unexpected positional argument 'extra'" in doc["error"], doc
PY
	expect_usage args-selftest-json --self-test --json

	echo "FRAME_PROBE_JSON_SELFTEST cases=$cases status=ok"
}

if (( SELF_TEST )); then
	if (( ARG_COUNT > 1 )); then
		cli_error "--self-test cannot be combined with other arguments"
	fi
	self_test
	exit 0
fi

if [[ "$ROUTE" != /* ]]; then
	ROUTE="$ROOT/$ROUTE"
fi
if [[ ! -f "$ROUTE" ]]; then
	if (( JSON )); then
		emit_error_json frame_probe.usage "route not found: $(basename "$ROUTE")"
	fi
	fail "route not found: $ROUTE"
fi

ROUTE_NAME="$(basename "$ROUTE")"
SCENE_ARGS=()
ROUTE_KIND="terrain"
case "$ROUTE_NAME" in
	phase0_city_early.json) ROUTE_KIND="city"; [[ -n "$CITY_TIER" && "$CITY_TIER" != "early" ]] && cli_error "--city-tier '$CITY_TIER' conflicts with $ROUTE_NAME"; CITY_TIER="early" ;;
	phase0_city_mid.json) ROUTE_KIND="city"; [[ -n "$CITY_TIER" && "$CITY_TIER" != "mid" ]] && cli_error "--city-tier '$CITY_TIER' conflicts with $ROUTE_NAME"; CITY_TIER="mid" ;;
	phase0_city_late.json) ROUTE_KIND="city"; [[ -n "$CITY_TIER" && "$CITY_TIER" != "late" ]] && cli_error "--city-tier '$CITY_TIER' conflicts with $ROUTE_NAME"; CITY_TIER="late" ;;
	phase0_city_*.json)
		[[ -n "$CITY_TIER" ]] || cli_error "city route $ROUTE_NAME needs --city-tier early|mid|late"
		ROUTE_KIND="city"
		;;
	phase0_voxel_*.json) ROUTE_KIND="voxel" ;;
esac
if [[ "$ROUTE_KIND" == "city" ]]; then
	case "$CITY_TIER" in
		early|mid|late) ;;
		*) cli_error "--city-tier must be early, mid, or late (got '$CITY_TIER')" ;;
	esac
	SCENE_ARGS+=(--city-tier "$CITY_TIER")
elif [[ "$ROUTE_KIND" == "voxel" ]]; then
	[[ -n "$VOXEL_INSTANCES" ]] || cli_error "voxel route $ROUTE_NAME needs --voxel-instances N (or VOXEL_INSTANCES)"
	[[ "$VOXEL_INSTANCES" =~ ^[1-9][0-9]*$ ]] || cli_error "--voxel-instances must be a positive integer (got '$VOXEL_INSTANCES')"
	SCENE_ARGS+=(--voxel-instances "$VOXEL_INSTANCES")
elif [[ -n "$CITY_TIER" ]]; then
	cli_error "--city-tier is only valid for phase0_city_* routes (got $ROUTE_NAME)"
fi

if [[ -n "$WARMUP" ]]; then
	SCENE_ARGS+=(--warmup "$WARMUP")
fi

if [[ "$SMOKE" == "1" && -z "$WARMUP" ]]; then
	SCENE_ARGS+=(--warmup 1)
fi

if [[ -z "$OUT" ]]; then
	STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
	OUT="$ROOT/benchmarks/results/frame_probe/frame_probe_${STAMP}.json"
elif [[ -d "$OUT" || "$OUT" == */ ]]; then
	STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
	OUT="${OUT%/}/frame_probe_${STAMP}.json"
fi
mkdir -p "$(dirname "$OUT")"
if [[ "$OUT" == *.json ]]; then
	OUT_MD="${OUT%.json}.md"
else
	OUT_MD="${OUT}.md"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

HEADLESS=0
if [[ "$FORCE_HEADLESS" == "1" ]]; then
	HEADLESS=1
elif [[ -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
	HEADLESS=1
fi

if [[ "$HEADLESS" == "1" ]]; then
	echo "frame_probe: no display (or --headless); running headless. Frame times are not representative of rendering." >&2
fi

if [[ "${FRAME_PROBE_SKIP_BUILD:-0}" != "1" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

IMPORT_TIMEOUT="${IMPORT_TIMEOUT:-180}"
if ! timeout "$IMPORT_TIMEOUT" "$GODOT_BIN" --headless --path "$ROOT/godot" --import >"$TMP/import.log" 2>&1; then
	# Godot 4.7 can abort the first headless import while creating the project
	# cache; retry once, mirroring bench_godot.sh.
	if ! timeout "$IMPORT_TIMEOUT" "$GODOT_BIN" --headless --path "$ROOT/godot" --import >>"$TMP/import.log" 2>&1; then
		if (( JSON )); then
			emit_error_json frame_probe.import_failed "Godot import failed (check GODOT)"
		fi
		echo "frame_probe: Godot import failed" >&2
		tail -20 "$TMP/import.log" >&2 || true
		exit 1
	fi
fi

GODOT_FLAGS=()
if [[ "$HEADLESS" == "1" ]]; then
	GODOT_FLAGS+=(--headless)
fi

RUN_TIMEOUT="${GODOT_TIMEOUT:-$((SECONDS_TO_RUN + 240))}"
for run in $(seq 1 "$RUNS"); do
	RUN_JSON="$TMP/run_${run}.json"
	RUN_LOG="$TMP/run_${run}.log"
	if timeout "$RUN_TIMEOUT" "$GODOT_BIN" ${GODOT_FLAGS[@]+"${GODOT_FLAGS[@]}"} --path "$ROOT/godot" \
		res://benchmark.tscn -- \
		--route "$ROUTE" \
		--output "$RUN_JSON" \
		--duration "$SECONDS_TO_RUN" \
		${SCENE_ARGS[@]+"${SCENE_ARGS[@]}"} >"$RUN_LOG" 2>&1; then
		:
	else
		status=$?
		message="run $run failed or timed out after ${RUN_TIMEOUT}s (exit $status)"
		echo "frame_probe: $message" >&2
		tail -20 "$RUN_LOG" >&2 || true
		if (( JSON )); then
			emit_godot_error "$run" "$message"
		fi
		exit "$status"
	fi
	if [[ ! -s "$RUN_JSON" ]]; then
		if (( JSON )); then
			emit_error_json frame_probe.invalid_report "run $run wrote no report"
		fi
		fail "run $run wrote no report: $RUN_JSON"
	fi
	echo "frame_probe: run $run/$RUNS complete" >&2
done

ROUTE_SHA="$(sha256sum "$ROUTE" | awk '{print $1}')"
COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)"
DIRTY=""
if [[ -n "$COMMIT" ]]; then
	if [[ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null || true)" ]]; then
		DIRTY=1
	else
		DIRTY=0
	fi
fi
case "$ROUTE" in
	"$ROOT"/*) ROUTE_LABEL="${ROUTE#"$ROOT"/}" ;;
	*) ROUTE_LABEL="$ROUTE" ;;
esac

python3 - "$TMP" "$ROUTE_LABEL" "$ROUTE_SHA" "$SECONDS_TO_RUN" "$RUNS" \
	"$COMMIT" "$DIRTY" "$HEADLESS" "$SMOKE" "$OUT" "$OUT_MD" "$JSON" <<'PY'
import json
import math
import pathlib
import platform
import re
import shutil
import statistics
import subprocess
import sys
from datetime import datetime, timezone

(
    tmp,
    route_label,
    route_sha,
    seconds_s,
    runs_s,
    commit,
    dirty_s,
    headless_s,
    smoke_s,
    out_path,
    out_md,
    json_s,
) = sys.argv[1:13]

tmp = pathlib.Path(tmp)
out_path = pathlib.Path(out_path)
out_md = pathlib.Path(out_md)
seconds = int(seconds_s)
runs = int(runs_s)
smoke = smoke_s == "1"
forced_headless = headless_s == "1"
json_mode = json_s == "1"

def fatal(message, code="frame_probe.invalid_report"):
    """Report a bad sample on stderr and exit 1; JSON mode also gets an object."""
    text = " ".join(str(message).split())
    if json_mode:
        clean = text.replace(str(tmp) + "/", "").replace(str(tmp), "")
        if len(clean) > 240:
            clean = clean[:237] + "..."
        print(json.dumps(
            {"code": code, "error": clean, "status": "error"},
            sort_keys=True,
            separators=(",", ":"),
            ensure_ascii=True,
        ))
    raise SystemExit(f"frame_probe: {text}")

def command(args, timeout=5):
    if shutil.which(args[0]) is None and not pathlib.Path(args[0]).exists():
        return None
    try:
        completed = subprocess.run(
            args,
            capture_output=True,
            text=True,
            timeout=timeout,
            env={"LC_ALL": "C", "PATH": "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"},
        )
    except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired):
        return None
    if completed.returncode != 0:
        return None
    return completed.stdout.strip()

def finite_positive(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and value > 0

records = []
for index in range(1, runs + 1):
    path = tmp / f"run_{index}.json"
    try:
        record = json.loads(path.read_text())
    except (OSError, json.JSONDecodeError) as error:
        fatal(f"cannot read {path}: {error}")
    results = record.get("results") or {}
    missing = [key for key in ("fps_avg", "frametime_ms_median", "frametime_ms_p95", "frametime_ms_p99") if key not in results]
    if missing:
        fatal(f"run {index} is missing results keys {missing}")
    invalid = [key for key in ("fps_avg", "frametime_ms_median", "frametime_ms_p95", "frametime_ms_p99") if not finite_positive(results[key])]
    if invalid:
        fatal(f"run {index} has non-finite/non-positive results {invalid}")
    frames = record.get("frames")
    if not isinstance(frames, int) or frames <= 0:
        fatal(f"run {index} recorded no frames")
    records.append(record)

def median_of(key):
    return statistics.median(record["results"][key] for record in records)

first = records[0]
headless = bool(first.get("headless")) or forced_headless
if any(bool(record.get("headless")) != headless for record in records):
    fatal("runs disagree on headless mode")

hardware_engine = first.get("hardware") or {}
engine = first.get("engine") or {}

# CPU: /proc/cpuinfo is authoritative when present.
cpu_name = None
cpu_cores = None
cpu_logical = None
cpuinfo = pathlib.Path("/proc/cpuinfo")
if cpuinfo.exists():
    text = cpuinfo.read_text(errors="replace")
    match = re.search(r"^model name\s*:\s*(.+)$", text, re.MULTILINE)
    if match:
        cpu_name = match.group(1).strip()
    logical = len(re.findall(r"^processor\s*:", text, re.MULTILINE))
    if logical:
        cpu_logical = logical
    pairs = set(re.findall(r"^physical id\s*:\s*(\d+)$[\s\S]*?^core id\s*:\s*(\d+)$", text, re.MULTILINE))
    if pairs:
        cpu_cores = len(pairs)
if cpu_name is None:
    cpu_name = hardware_engine.get("processor") or None
if cpu_logical is None:
    value = hardware_engine.get("logical_processor_count")
    cpu_logical = int(value) if isinstance(value, int) and value > 0 else None
if cpu_cores is None and cpu_logical is not None:
    cpu_cores = cpu_logical

ram_gb = None
meminfo = pathlib.Path("/proc/meminfo")
if meminfo.exists():
    match = re.search(r"^MemTotal:\s*(\d+)\s*kB$", meminfo.read_text(errors="replace"), re.MULTILINE)
    if match:
        ram_gb = round(int(match.group(1)) / 1024 / 1024, 1)

kernel = platform.release() or None
os_name = hardware_engine.get("os") or platform.system() or None
os_version = hardware_engine.get("os_version") or platform.version() or None
os_release = pathlib.Path("/etc/os-release")
if os_release.exists():
    for line in os_release.read_text(errors="replace").splitlines():
        if line.startswith("PRETTY_NAME="):
            os_name = line.split("=", 1)[1].strip().strip('"')
            break

# GPU: nvidia-smi first, then lspci, then the engine's adapter name.
gpu = None
gpu_memory_mb = None
gpu_driver = None
smi = command(["nvidia-smi", "-i", "0", "--query-gpu=name,memory.total,driver_version", "--format=csv,noheader"])
if smi:
    first_line = smi.splitlines()[0]
    parts = [part.strip() for part in first_line.split(",")]
    if parts and parts[0] and parts[0] != "N/A":
        gpu = parts[0]
    if len(parts) > 1:
        match = re.match(r"(\d+)", parts[1])
        if match:
            gpu_memory_mb = int(match.group(1))
    if len(parts) > 2 and parts[2] and parts[2] != "N/A":
        gpu_driver = parts[2]

gpu_pci = None
lspci = command(["lspci", "-nn"])
if lspci:
    controllers = [
        line.strip()
        for line in lspci.splitlines()
        if re.search(r"\b(VGA compatible controller|3D controller|Display controller)\b", line)
    ]
    if controllers:
        chosen = next((line for line in controllers if re.search(r"NVIDIA|GeForce|Radeon|Arc", line)), controllers[0])
        gpu_pci = chosen
        match = re.match(r"^\S+\s+[^:]+:\s*(.+)$", chosen)
        if gpu is None and match:
            gpu = match.group(1).strip()

adapter = hardware_engine.get("video_adapter")
if isinstance(adapter, str) and adapter.strip().lower() in {"unknown", "n/a", ""}:
    adapter = None
if gpu is None and adapter:
    gpu = adapter.strip()
gpu_vendor = hardware_engine.get("video_vendor") or None
if isinstance(gpu_vendor, str) and gpu_vendor.strip().lower() in {"unknown", "n/a", ""}:
    gpu_vendor = None
gpu_api = hardware_engine.get("video_api") or None
if isinstance(gpu_api, str) and gpu_api.strip().lower() in {"unknown", "n/a", ""}:
    gpu_api = None

window = hardware_engine.get("window_size")
resolution = None
if isinstance(window, list) and len(window) == 2 and all(isinstance(item, int) and item > 0 for item in window):
    resolution = [window[0], window[1]]
if headless:
    # Headless DisplayServer has no real surface; do not report a resolution
    # that was never rendered.
    resolution = None

refresh_rate = hardware_engine.get("refresh_rate_hz")
if not isinstance(refresh_rate, (int, float)) or isinstance(refresh_rate, bool) or refresh_rate <= 0:
    refresh_rate = None

def text_or_none(value):
    return value if isinstance(value, str) and value.strip() else None

hardware = {
    "cpu": text_or_none(cpu_name),
    "cpu_physical_cores": cpu_cores,
    "cpu_logical_cores": cpu_logical,
    "ram_gb": ram_gb,
    "gpu": text_or_none(gpu),
    "gpu_vendor": text_or_none(gpu_vendor),
    "gpu_renderer": text_or_none(adapter),
    "gpu_memory_mb": gpu_memory_mb,
    "gpu_driver": text_or_none(gpu_driver),
    "gpu_api": text_or_none(gpu_api),
    "gpu_pci": text_or_none(gpu_pci),
    "os": text_or_none(os_name),
    "os_version": text_or_none(os_version),
    "kernel": kernel,
    "display_server": text_or_none(hardware_engine.get("display_server")),
    "refresh_rate_hz": refresh_rate,
    "resolution": resolution,
}

results = {
    "fps_avg": median_of("fps_avg"),
    "fps_min": min(record["results"]["fps_avg"] for record in records),
    "fps_low_1pct": median_of("fps_low_1pct"),
    "frametime_ms_p50": median_of("frametime_ms_median"),
    "frametime_ms_p95": median_of("frametime_ms_p95"),
    "frametime_ms_p99": median_of("frametime_ms_p99"),
    "hitches_16ms": median_of("hitches_16ms"),
    "hitches_33ms": median_of("hitches_33ms"),
    "frames": int(statistics.median(record.get("frames", 0) for record in records)),
}

per_run = []
for index, record in enumerate(records, start=1):
    metrics = record["results"]
    per_run.append({
        "run": index,
        "fps_avg": metrics["fps_avg"],
        "fps_low_1pct": metrics.get("fps_low_1pct"),
        "frametime_ms_p50": metrics["frametime_ms_median"],
        "frametime_ms_p95": metrics["frametime_ms_p95"],
        "frametime_ms_p99": metrics["frametime_ms_p99"],
        "frametime_ms_min": metrics.get("frametime_ms_min"),
        "frametime_ms_max": metrics.get("frametime_ms_max"),
        "frames": record.get("frames"),
    })

report = {
    "format_version": 1,
    "suite": "frame_probe",
    "generated_at": datetime.now(timezone.utc).isoformat(),
    "smoke": smoke,
    "mode": "headless" if headless else "windowed",
    "headless": headless,
    "representative": not headless,
    "route": {
        "path": route_label,
        "id": first.get("route"),
        "sha256": route_sha,
    },
    "config": {
        "seconds": seconds,
        "runs": runs,
        "warmup_s": first.get("warmup_s"),
        "requested_headless": forced_headless,
    },
    "build": {
        "commit": commit or None,
        "dirty": None if dirty_s == "" else dirty_s == "1",
    },
    "engine": engine,
    "hardware": hardware,
    "results": results,
    "runs": per_run,
    "notes": [
        "Headless runs do not measure rendering; use a display and the target hardware for release evidence."
        if headless else
        "Frame times were measured with a display at the window size recorded in hardware.resolution.",
        "Missing hardware fields are null; values are not inferred or invented.",
    ],
}

if smoke:
    # --smoke is a harness check: the report must parse and carry real
    # frame-time numbers from at least one run.
    for key in ("fps_avg", "frametime_ms_p50", "frametime_ms_p95", "frametime_ms_p99"):
        value = results[key]
        if not finite_positive(value):
            fatal(f"smoke failed: results.{key}={value!r}", code="frame_probe.smoke_failed")
    if len(per_run) != 1:
        fatal(f"smoke failed: expected 1 run, got {len(per_run)}", code="frame_probe.smoke_failed")
    if not commit:
        fatal("smoke failed: build commit is empty", code="frame_probe.smoke_failed")

def fmt(value, digits=1, suffix=""):
    if value is None:
        return "—"
    if isinstance(value, bool):
        return "yes" if value else "no"
    if isinstance(value, (int, float)):
        return f"{value:.{digits}f}{suffix}"
    return str(value)

lines = [
    "# Minimum-spec frame probe",
    "",
    f"Generated: `{report['generated_at']}`",
    "",
    "| Field | Value |",
    "|---|---|",
    f"| Route | `{route_label}` ({first.get('route')}) |",
    f"| Route SHA-256 | `{route_sha}` |",
    f"| Mode | {report['mode']} |",
    f"| Representative | {fmt(report['representative'])} |",
    f"| Runs | {runs} × {seconds} s (warm-up {fmt(first.get('warmup_s'))} s) |",
    f"| Build | `{(commit or 'unknown')[:12]}`{'' if not report['build']['dirty'] else ' (dirty)'} |",
    f"| CPU | {fmt(hardware['cpu'])} |",
    f"| GPU | {fmt(hardware['gpu'])} |",
    f"| GPU driver | {fmt(hardware['gpu_driver'])} |",
    f"| Resolution | {fmt('x'.join(str(v) for v in resolution) if resolution else None)} |",
    f"| Engine | {fmt(engine.get('string') or engine.get('version'))} |",
    "",
    f"## Results (median of {runs})",
    "",
    "| Metric | Value |",
    "|---|---:|",
    f"| Average FPS | {fmt(results['fps_avg'], 1)} |",
    f"| Worst-run average FPS | {fmt(results['fps_min'], 1)} |",
    f"| 1% low FPS | {fmt(results['fps_low_1pct'], 1)} |",
    f"| Frame time p50 | {fmt(results['frametime_ms_p50'], 2, ' ms')} |",
    f"| Frame time p95 | {fmt(results['frametime_ms_p95'], 2, ' ms')} |",
    f"| Frame time p99 | {fmt(results['frametime_ms_p99'], 2, ' ms')} |",
    f"| Hitches > 16 ms | {fmt(results['hitches_16ms'], 0)} |",
    f"| Frames per run | {fmt(results['frames'], 0)} |",
    "",
    "## Per run",
    "",
    "| Run | FPS avg | p50 ms | p95 ms | p99 ms | Frames |",
    "|---:|---:|---:|---:|---:|---:|",
]
for row in per_run:
    lines.append(
        f"| {row['run']} | {fmt(row['fps_avg'], 1)} | {fmt(row['frametime_ms_p50'], 2)} | "
        f"{fmt(row['frametime_ms_p95'], 2)} | {fmt(row['frametime_ms_p99'], 2)} | {fmt(row['frames'], 0)} |"
    )

lines += [
    "",
    "## Hardware",
    "",
    "| Field | Value |",
    "|---|---|",
    f"| CPU | {fmt(hardware['cpu'])} |",
    f"| Cores / threads | {fmt(hardware['cpu_physical_cores'], 0)} / {fmt(hardware['cpu_logical_cores'], 0)} |",
    f"| RAM | {fmt(hardware['ram_gb'], 1, ' GB')} |",
    f"| GPU | {fmt(hardware['gpu'])} |",
    f"| GPU vendor | {fmt(hardware['gpu_vendor'])} |",
    f"| GPU renderer (engine) | {fmt(hardware['gpu_renderer'])} |",
    f"| GPU memory | {fmt(hardware['gpu_memory_mb'], 0, ' MB')} |",
    f"| GPU driver | {fmt(hardware['gpu_driver'])} |",
    f"| GPU API | {fmt(hardware['gpu_api'])} |",
    f"| GPU PCI | {fmt(hardware['gpu_pci'])} |",
    f"| OS | {fmt(hardware['os'])} {fmt(hardware['os_version'])} |",
    f"| Kernel | {fmt(hardware['kernel'])} |",
    f"| Display server | {fmt(hardware['display_server'])} |",
    f"| Resolution | {fmt('x'.join(str(v) for v in resolution) if resolution else None)} |",
    f"| Refresh rate | {fmt(hardware['refresh_rate_hz'], 0, ' Hz')} |",
    "",
    "## Notes",
    "",
]
lines.extend(f"- {note}" for note in report["notes"])
lines += [
    "- A real minimum-spec result still requires the actual minimum-spec hardware, a display, and a clean run.",
    "- `null` means the field could not be detected; it is never guessed.",
    "",
]

out_path.parent.mkdir(parents=True, exist_ok=True)
tmp_json = out_path.with_suffix(out_path.suffix + ".tmp")
tmp_json.write_text(json.dumps(report, indent=2) + "\n")
tmp_json.replace(out_path)
out_md.write_text("\n".join(lines))

marker = (
    f"FRAME_PROBE status=ok fps={results['fps_avg']:.1f} p95_ms={results['frametime_ms_p95']:.2f} "
    f"mode={report['mode']} runs={runs} report={out_path}"
)
if json_mode:
    # The marker moves to stderr so stdout carries exactly one JSON object.
    print(marker, file=sys.stderr)
    print(json.dumps(
        {
            "duration": seconds,
            "per_run": per_run,
            "results": results,
            "route": pathlib.Path(route_label).name,
            "runs": runs,
            "status": "ok",
        },
        sort_keys=True,
        separators=(",", ":"),
        ensure_ascii=True,
    ))
else:
    print(marker)
PY

if [[ "$SMOKE" == "1" ]]; then
	# The Python block already asserted the parsed fields; re-open the file to
	# prove the on-disk report is valid JSON with the expected shape.
	python3 - "$OUT" <<'PY'
import json
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
data = json.loads(path.read_text())
if data.get("suite") != "frame_probe" or not data.get("smoke"):
    raise SystemExit("frame_probe smoke failed: unexpected report identity")
results = data.get("results") or {}
for key in ("fps_avg", "frametime_ms_p50", "frametime_ms_p95", "frametime_ms_p99"):
    if not isinstance(results.get(key), (int, float)) or results[key] <= 0:
        raise SystemExit(f"frame_probe smoke failed: results.{key} is empty")
if not data.get("runs"):
    raise SystemExit("frame_probe smoke failed: no per-run records")
PY
fi
