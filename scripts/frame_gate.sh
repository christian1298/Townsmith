#!/usr/bin/env bash
# Run the frame probe and compare it against a recorded baseline.
#
#   ./scripts/frame_gate.sh --baseline benchmarks/results/frame_probe/late_rtx3060.json \
#       --route benchmarks/routes/phase0_city_late.json --runs 3 --seconds 60
#
#   ./scripts/frame_gate.sh --baseline base.json --reuse candidate.json
#
#   ./scripts/frame_gate.sh --self-test
#
# The probe needs real target hardware and a display; this wrapper adds no
# measurement of its own. `--reuse` exists so a recorded candidate can be
# compared without re-running the probe.
#
# Default text output is unchanged: the probe/comparator markers and the final
# `FRAME_GATE status=ok ...` line. `--json` prints exactly one compact,
# key-sorted JSON object on stdout instead (child process output goes to
# stderr):
#
#   {"checks":[{"id":"headless","status":"pass","threshold":"false",
#               "value":false},
#              {"id":"route","status":"pass","threshold":"phase0_city_late",
#               "value":"phase0_city_late"},
#              {"id":"mode",...},
#              {"id":"fps","status":"pass","threshold":">=-5","value":0.7},
#              {"id":"p95","status":"pass","threshold":"<=5","value":-0.6}],
#    "duration":60,
#    "metrics":{"baseline_fps":60.0,"baseline_p95_ms":16.0,
#               "candidate_fps":60.4,"candidate_p95_ms":15.9,
#               "fps_delta_pct":0.7,"p95_delta_pct":-0.6,
#               "tolerance_pct":5.0},
#    "route":"phase0_city_late.json","runs":3,"status":"pass"}
#
# (shown wrapped; the real output is one line). `status` is `pass` (exit 0),
# `fail` (exit 1: a regression or an incomparable report), or `insufficient`
# (exit 2: missing/unreadable report). `checks` lists every check the gate
# evaluated, in order, with pass/fail; `metrics` holds the measured values,
# the percent deltas, and the tolerance. `route` is a base name, never a path.
# `runs`/`duration` come from the candidate report's config when it records
# them (the actual measurement), else from --runs/--seconds. No timestamps or
# absolute paths are included.
#
# Strict CLI: --json may be given once, takes no value, and cannot be combined
# with --self-test; unknown flags and extra positionals exit 2 with one bounded
# line on stderr (plus {"code":"frame_gate.usage","error":"...","status":"error"}
# on stdout when --json was supplied).
#
# --self-test runs the comparator self-test and deterministic JSON contract
# cases over frame-probe report fixtures and a fake Godot (pass, fail,
# insufficient data, the probe path, and strict flags). It never launches real
# Godot and never writes benchmarks/results; on success it prints
#   FRAME_GATE_JSON_SELFTEST cases=<n> status=ok
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
BASELINE=""
CANDIDATE=""
ROUTE="$ROOT/benchmarks/routes/phase0_city_late.json"
RUNS=3
SECONDS_TO_RUN=60
TOLERANCE=5
ALLOW_HEADLESS=0
PASSTHROUGH=()
JSON=0
SELF_TEST=0
EXPLICIT=0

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
  --json                Print one compact JSON summary instead of the text lines
  --self-test           Run the comparator and JSON contract self-tests
  -h, --help            Show this help
USAGE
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
    allow_nan=False,
))
PY
}

# A --json was requested somewhere on the command line, so strict-CLI
# failures still emit the machine-readable error object.
JSON_HINT=0
for arg in "$@"; do
	case "$arg" in
		--json) JSON_HINT=1 ;;
	esac
done

cli_error() {
	local message
	message="$(bounded "$1" 240)"
	echo "frame_gate: $message" >&2
	if (( JSON_HINT )); then
		emit_error_json frame_gate.usage "$message"
	fi
	exit 2
}

fail() {
	echo "frame_gate: $*" >&2
	exit 2
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--baseline) [[ $# -ge 2 ]] || cli_error "--baseline needs a path"; BASELINE="$2"; EXPLICIT=1; shift 2 ;;
		--reuse) [[ $# -ge 2 ]] || cli_error "--reuse needs a path"; CANDIDATE="$2"; EXPLICIT=1; shift 2 ;;
		--route) [[ $# -ge 2 ]] || cli_error "--route needs a path"; ROUTE="$2"; EXPLICIT=1; shift 2 ;;
		--runs) [[ $# -ge 2 ]] || cli_error "--runs needs a value"; RUNS="$2"; EXPLICIT=1; shift 2 ;;
		--seconds) [[ $# -ge 2 ]] || cli_error "--seconds needs a value"; SECONDS_TO_RUN="$2"; EXPLICIT=1; shift 2 ;;
		--tolerance) [[ $# -ge 2 ]] || cli_error "--tolerance needs a value"; TOLERANCE="$2"; EXPLICIT=1; shift 2 ;;
		--allow-headless) ALLOW_HEADLESS=1; EXPLICIT=1; shift ;;
		--json)
			if (( JSON )); then
				cli_error "duplicate --json"
			fi
			JSON=1
			EXPLICIT=1
			shift
			;;
		--json=*) cli_error "--json does not take a value" ;;
		--self-test)
			if (( SELF_TEST )); then
				cli_error "duplicate --self-test"
			fi
			SELF_TEST=1
			shift
			;;
		--self-test=*) cli_error "--self-test does not take a value" ;;
		-h|--help) usage; exit 0 ;;
		--) cli_error "unknown argument: $1" ;;
		-*) cli_error "unknown argument: $1" ;;
		*) cli_error "unexpected positional argument: $1" ;;
	esac
done

# --- JSON summary ----------------------------------------------------------

# Build the one-line --json object from the comparator payload plus the run
# identity. Absolute paths never reach the output: the route is reduced to a
# base name and the error text is caller-supplied and bounded.
frame_summary() {
	local status="$1" payload="$2" candidate="$3" route_hint="$4" runs="$5" duration="$6" error="${7:-}"
	GATE_STATUS="$status" GATE_PAYLOAD="$payload" GATE_CANDIDATE="$candidate" \
		GATE_ROUTE="$route_hint" GATE_RUNS="$runs" GATE_DURATION="$duration" \
		GATE_ERROR="$error" python3 - <<'PY'
import json
import os
import pathlib

status = os.environ["GATE_STATUS"]
try:
    payload = json.loads(os.environ["GATE_PAYLOAD"]) if os.environ["GATE_PAYLOAD"].strip() else {}
except json.JSONDecodeError:
    payload = {}
if not isinstance(payload, dict):
    payload = {}

checks = payload.get("checks")
if not isinstance(checks, list):
    checks = []
metrics = payload.get("metrics")
if not isinstance(metrics, dict):
    metrics = {}

document = {
    "checks": checks,
    "duration": int(os.environ["GATE_DURATION"]),
    "metrics": metrics,
    "route": pathlib.Path(os.environ["GATE_ROUTE"]).name,
    "runs": int(os.environ["GATE_RUNS"]),
    "status": {"0": "pass", "1": "fail"}.get(status, "insufficient"),
}

# Check rows come from the comparator; a hand-written report without a route id
# could hand us an absolute path as a value or threshold. Keep base names only.
for row in document["checks"]:
    if not isinstance(row, dict):
        continue
    for key in ("value", "threshold"):
        value = row.get(key)
        if isinstance(value, str) and value.startswith("/"):
            row[key] = pathlib.Path(value).name

# The candidate report carries the route and run shape that were actually
# measured; prefer them over the wrapper's configured defaults.
try:
    report = json.loads(
        pathlib.Path(os.environ["GATE_CANDIDATE"]).read_text(encoding="utf-8")
    )
except (OSError, json.JSONDecodeError):
    report = None
if isinstance(report, dict):
    route = report.get("route")
    if isinstance(route, dict):
        name = str(route.get("path") or route.get("id") or "")
    elif isinstance(route, str):
        name = route
    else:
        name = ""
    if name:
        document["route"] = pathlib.Path(name).name
    config = report.get("config")
    if isinstance(config, dict):
        if isinstance(config.get("runs"), int):
            document["runs"] = config["runs"]
        if isinstance(config.get("seconds"), int):
            document["duration"] = config["seconds"]

error = os.environ.get("GATE_ERROR", "")
if error:
    document["error"] = " ".join(error.split())[:240]

print(json.dumps(
    document,
    sort_keys=True,
    separators=(",", ":"),
    ensure_ascii=True,
    allow_nan=False,
))
PY
}

# --- self-test -------------------------------------------------------------

self_test() {
	local tmp
	SELFTEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-frame-gate-selftest.XXXXXX")"
	trap 'rm -rf "${SELFTEST_DIR:-}"' EXIT
	tmp="$SELFTEST_DIR"

	# The comparator self-test is unchanged; the JSON contract cases follow.
	python3 "$ROOT/scripts/frame_compare.py" --self-test

	local fake_dir="$tmp/bin" fake="$tmp/bin/godot" route="$tmp/route.json"
	mkdir -p "$fake_dir"
	printf '{}\n' > "$route"
	cat > "$fake" <<'FAKE'
#!/usr/bin/env bash
# Deterministic fake Godot for frame_gate.sh --self-test: answer the import
# step, and write a fixed frame-probe run report when --output is requested.
set -euo pipefail
out=""
for ((i = 1; i <= $#; i++)); do
	if [[ "${!i}" == "--output" ]]; then
		j=$((i + 1))
		out="${!j}"
	fi
done
[[ -n "$out" ]] || exit 0
python3 - "$out" <<'PY'
import json
import sys

with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump({
        "results": {
            "fps_avg": 60.0,
            "fps_low_1pct": 55.0,
            "frametime_ms_median": 16.0,
            "frametime_ms_p95": 16.6,
            "frametime_ms_p99": 18.0,
            "hitches_16ms": 0,
            "hitches_33ms": 0,
        },
        "frames": 60,
        "headless": True,
        "route": "phase0_city_late",
    }, handle)
PY
FAKE
	chmod +x "$fake"

	python3 - "$tmp" <<'PY'
import json
import pathlib
import sys

tmp = pathlib.Path(sys.argv[1])


def report(name, fps, p95, route="phase0_city_late", mode="windowed", config=None):
    document = {
        "suite": "frame_probe",
        "mode": mode,
        "headless": mode == "headless",
        "route": {"id": route},
        "results": {"fps_avg": fps, "frametime_ms_p95": p95},
    }
    if config:
        document["config"] = config
    (tmp / name).write_text(json.dumps(document) + "\n", encoding="utf-8")


report("baseline.json", 60.0, 16.0, config={"runs": 3, "seconds": 60})
report("pass.json", 60.4, 15.9, config={"runs": 2, "seconds": 9})
report("fps_fail.json", 54.0, 16.0)
report("p95_fail.json", 60.0, 18.5)
report("headless.json", 60.0, 16.0, mode="headless")
report("probe_baseline.json", 60.0, 16.6, mode="headless")
(tmp / "invalid.json").write_text("{", encoding="utf-8")
PY

	local cases=0 out err rc
	fail_case() {
		echo "FRAME_GATE_JSON_SELFTEST case=$1 status=fail reason=$(bounded "$2" 240)" >&2
		exit 1
	}
	expect_rc() {
		local label="$1" want="$2" got="$3"
		[[ "$got" -eq "$want" ]] || fail_case "$label" "expected exit $want, got $got"
	}
	run_gate() {
		rc=0
		out="$("$SELF" "$@" 2>"$tmp/err")" || rc=$?
		err="$(cat "$tmp/err")"
	}
	expect_one_line() {
		local label="$1"
		[[ -n "$out" ]] || fail_case "$label" "one JSON object: empty stdout"
		[[ "$out" != *$'\n'* ]] || fail_case "$label" "one JSON object: multiple lines"
	}

	# 1. Text mode is unchanged: comparator marker plus the gate marker last.
	run_gate --baseline "$tmp/baseline.json" --reuse "$tmp/pass.json" --allow-headless
	expect_rc text-pass-exit 0 "$rc"
	[[ "$out" == FRAME_COMPARE\ status=ok\ baseline=60.0\ candidate=60.4\ * ]] ||
		fail_case text-pass "FRAME_COMPARE marker" "$out"
	[[ "$(tail -1 <<<"$out")" == FRAME_GATE\ status=ok\ * ]] ||
		fail_case text-pass "FRAME_GATE marker last" "$out"
	cases=$((cases + 1))

	# 2. --json pass: one canonical object; the candidate report's recorded
	# runs/duration win over the wrapper defaults; no headless check when
	# --allow-headless is explicit.
	run_gate --json --baseline "$tmp/baseline.json" --reuse "$tmp/pass.json" --allow-headless
	expect_rc json-pass-exit 0 "$rc"
	expect_one_line json-pass
	python3 - "$out" "$tmp" <<'PY' || fail_case json-pass "json contract" "$out"
import json
import sys

raw, tmp = sys.argv[1], sys.argv[2]
doc = json.loads(raw)
assert raw == json.dumps(doc, sort_keys=True, separators=(",", ":"), ensure_ascii=True), "not canonical"
assert set(doc) == {"checks", "duration", "metrics", "route", "runs", "status"}, sorted(doc)
assert doc["status"] == "pass", doc["status"]
assert doc["route"] == "phase0_city_late", doc["route"]
assert doc["runs"] == 2 and doc["duration"] == 9, doc
assert [c["id"] for c in doc["checks"]] == ["route", "mode", "fps", "p95"], doc["checks"]
assert all(c["status"] == "pass" for c in doc["checks"]), doc["checks"]
metrics = doc["metrics"]
assert metrics["baseline_fps"] == 60.0 and metrics["candidate_fps"] == 60.4, metrics
assert metrics["fps_delta_pct"] == 0.7 and metrics["p95_delta_pct"] == -0.6, metrics
assert metrics["tolerance_pct"] == 5.0, metrics
assert tmp not in raw, "absolute path leaked"
PY
	cases=$((cases + 1))

	# 3. Repeated --json is byte-identical.
	local first_json="$out"
	run_gate --json --baseline "$tmp/baseline.json" --reuse "$tmp/pass.json" --allow-headless
	expect_rc json-repeat-exit 0 "$rc"
	[[ "$out" == "$first_json" ]] || fail_case json-repeat "identical repeated JSON" "$out"
	cases=$((cases + 1))

	# 4. FPS regression: exit 1, both metric checks evaluated, fps fails.
	run_gate --json --baseline "$tmp/baseline.json" --reuse "$tmp/fps_fail.json" --allow-headless
	expect_rc json-fps-fail-exit 1 "$rc"
	expect_one_line json-fps-fail
	python3 - "$out" <<'PY' || fail_case json-fps-fail "fps failure contract" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc["status"] == "fail", doc["status"]
checks = {c["id"]: c for c in doc["checks"]}
assert checks["fps"]["status"] == "fail", checks
assert checks["p95"]["status"] == "pass", checks
assert doc["metrics"]["fps_delta_pct"] == -10.0, doc["metrics"]
PY
	cases=$((cases + 1))

	# 5. p95 regression: exit 1, fps passes, p95 fails.
	run_gate --json --baseline "$tmp/baseline.json" --reuse "$tmp/p95_fail.json" --allow-headless
	expect_rc json-p95-fail-exit 1 "$rc"
	expect_one_line json-p95-fail
	python3 - "$out" <<'PY' || fail_case json-p95-fail "p95 failure contract" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc["status"] == "fail", doc["status"]
checks = {c["id"]: c for c in doc["checks"]}
assert checks["fps"]["status"] == "pass", checks
assert checks["p95"]["status"] == "fail", checks
PY
	cases=$((cases + 1))

	# 6. Headless report without --allow-headless: exit 1, only the headless
	# check is evaluated.
	run_gate --json --baseline "$tmp/baseline.json" --reuse "$tmp/headless.json"
	expect_rc json-headless-exit 1 "$rc"
	expect_one_line json-headless
	python3 - "$out" <<'PY' || fail_case json-headless "headless contract" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc["status"] == "fail", doc["status"]
assert [c["id"] for c in doc["checks"]] == ["headless"], doc["checks"]
assert doc["checks"][0]["status"] == "fail", doc["checks"]
assert doc["metrics"] == {}, doc["metrics"]
PY
	cases=$((cases + 1))

	# 7. Insufficient data: missing candidate, exit 2, bounded error without
	# the temp path.
	run_gate --json --baseline "$tmp/baseline.json" --reuse "$tmp/missing.json"
	expect_rc json-missing-exit 2 "$rc"
	expect_one_line json-missing
	python3 - "$out" "$tmp" <<'PY' || fail_case json-missing "missing candidate contract" "$out"
import json
import sys

raw, tmp = sys.argv[1], sys.argv[2]
doc = json.loads(raw)
assert doc["status"] == "insufficient", doc["status"]
assert doc["checks"] == [] and doc["metrics"] == {}, doc
assert doc["route"] == "phase0_city_late.json", doc["route"]
assert doc["runs"] == 3 and doc["duration"] == 60, doc
assert "missing.json" in doc["error"] and tmp not in raw, doc["error"]
assert len(doc["error"]) <= 240, len(doc["error"])
PY
	cases=$((cases + 1))

	# 8. Insufficient data: unreadable candidate JSON, exit 2.
	run_gate --json --baseline "$tmp/baseline.json" --reuse "$tmp/invalid.json"
	expect_rc json-invalid-exit 2 "$rc"
	expect_one_line json-invalid
	python3 - "$out" "$tmp" <<'PY' || fail_case json-invalid "invalid candidate contract" "$out"
import json
import sys

raw, tmp = sys.argv[1], sys.argv[2]
doc = json.loads(raw)
assert doc["status"] == "insufficient", doc["status"]
assert doc["error"].startswith("comparator failed with exit 2"), doc["error"]
assert tmp not in raw, "absolute path leaked"
PY
	cases=$((cases + 1))

	# 9. Strict flags: exit 2, one bounded stderr line, and one bounded error
	# object when an exact --json was supplied.
	expect_usage() {
		local label="$1"
		shift
		run_gate "$@"
		expect_rc "$label" 2 "$rc"
		[[ -n "$err" ]] || fail_case "$label" "bounded stderr: empty"
		(( ${#err} <= 400 )) || fail_case "$label" "bounded stderr: ${#err} bytes"
		[[ "$err" != *$'\n'* ]] || fail_case "$label" "single-line stderr: $err"
		cases=$((cases + 1))
	}
	expect_usage args-duplicate --json --json --baseline "$tmp/baseline.json" --reuse "$tmp/pass.json"
	python3 - "$out" <<'PY' || fail_case args-duplicate "duplicate --json object" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc["code"] == "frame_gate.usage" and doc["status"] == "error", doc
assert doc["error"] == "duplicate --json", doc
PY
	expect_usage args-json-value --json=1 --baseline "$tmp/baseline.json" --reuse "$tmp/pass.json"
	[[ -z "$out" ]] || fail_case args-json-value "empty stdout: $out"
	expect_usage args-unknown --json --bogus --baseline "$tmp/baseline.json"
	python3 - "$out" <<'PY' || fail_case args-unknown "unknown flag object" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc["code"] == "frame_gate.usage" and doc["status"] == "error", doc
assert "unknown argument: --bogus" in doc["error"], doc
PY
	expect_usage args-positional --json extra --baseline "$tmp/baseline.json"
	python3 - "$out" <<'PY' || fail_case args-positional "extra positional object" "$out"
import json
import sys

doc = json.loads(sys.argv[1])
assert doc["code"] == "frame_gate.usage", doc
assert "unexpected positional argument: extra" in doc["error"], doc
PY
	expect_usage args-selftest-json --self-test --json

	# 10. Probe path with a fake Godot: no real Godot, probe stdout is routed
	# to stderr so stdout stays one JSON object. The empty display variables
	# pin the probe to headless mode so the case is deterministic.
	DISPLAY= WAYLAND_DISPLAY= GODOT="$fake" FRAME_PROBE_SKIP_BUILD=1 TMPDIR="$tmp" \
		run_gate --json --allow-headless --baseline "$tmp/probe_baseline.json" \
		--route "$route" --runs 1 --seconds 1
	expect_rc probe-json-exit 0 "$rc"
	expect_one_line probe-json
	[[ "$err" == *"FRAME_PROBE status=ok"* ]] ||
		fail_case probe-json "probe marker on stderr" "$err"
	python3 - "$out" "$tmp" <<'PY' || fail_case probe-json "probe json contract" "$out"
import json
import sys

raw, tmp = sys.argv[1], sys.argv[2]
doc = json.loads(raw)
assert doc["status"] == "pass", doc["status"]
assert doc["route"] == "route.json", doc["route"]
assert doc["runs"] == 1 and doc["duration"] == 1, doc
assert all(c["status"] == "pass" for c in doc["checks"]), doc["checks"]
assert tmp not in raw, "absolute path leaked"
PY
	cases=$((cases + 1))

	echo "FRAME_GATE_JSON_SELFTEST cases=$cases status=ok"
}

if (( SELF_TEST )); then
	if (( EXPLICIT || JSON )); then
		cli_error "--self-test cannot be combined with other arguments"
	fi
	self_test
	exit 0
fi

# --- gate run --------------------------------------------------------------

if [[ -z "$BASELINE" ]]; then
	usage >&2
	cli_error "--baseline is required"
fi
if [[ ! -f "$BASELINE" ]]; then
	if (( JSON )); then
		emit_error_json frame_gate.usage "baseline not found: $(basename "$BASELINE")"
	fi
	fail "baseline not found: $BASELINE"
fi

if [[ -z "$CANDIDATE" ]]; then
	if ! command -v "${GODOT:-godot}" >/dev/null 2>&1; then
		if (( JSON )); then
			emit_error_json frame_gate.probe "Godot not found (set GODOT)"
		fi
		fail "Godot not found (set GODOT)"
	fi
	TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/frame-gate.XXXXXX")"
	trap 'rm -rf "$TMP_DIR"' EXIT
	CANDIDATE="$TMP_DIR/candidate.json"
	echo "FRAME_GATE probe route=$(basename "$ROUTE") runs=$RUNS seconds=$SECONDS_TO_RUN" >&2
	set +e
	if (( JSON )); then
		"$ROOT/scripts/frame_probe.sh" \
			--route "$ROUTE" --runs "$RUNS" --seconds "$SECONDS_TO_RUN" \
			--out "$CANDIDATE" "${PASSTHROUGH[@]}" >&2
	else
		"$ROOT/scripts/frame_probe.sh" \
			--route "$ROUTE" --runs "$RUNS" --seconds "$SECONDS_TO_RUN" \
			--out "$CANDIDATE" "${PASSTHROUGH[@]}"
	fi
	PROBE_STATUS=$?
	set -e
	if (( PROBE_STATUS != 0 )); then
		if (( JSON )); then
			emit_error_json frame_gate.probe "frame probe failed with exit $PROBE_STATUS"
		fi
		exit "$PROBE_STATUS"
	fi
fi

if [[ ! -f "$CANDIDATE" ]]; then
	if (( JSON )); then
		frame_summary 2 "" "$CANDIDATE" "$ROUTE" "$RUNS" "$SECONDS_TO_RUN" \
			"candidate not found: $(basename "$CANDIDATE")"
	fi
	fail "candidate not found: $CANDIDATE"
fi

ARGS=(--baseline "$BASELINE" --candidate "$CANDIDATE" --tolerance "$TOLERANCE")
[[ "$ALLOW_HEADLESS" == "1" ]] && ARGS+=(--allow-headless)
(( JSON )) && ARGS+=(--json)

set +e
OUTPUT="$(python3 "$ROOT/scripts/frame_compare.py" "${ARGS[@]}")"
STATUS=$?
set -e

if (( JSON )); then
	ERROR_TEXT=""
	if [[ $STATUS -gt 1 && -z "$OUTPUT" ]]; then
		ERROR_TEXT="comparator failed with exit $STATUS"
	fi
	frame_summary "$STATUS" "$OUTPUT" "$CANDIDATE" "$ROUTE" "$RUNS" "$SECONDS_TO_RUN" "$ERROR_TEXT"
else
	printf '%s\n' "$OUTPUT"
fi
if [[ $STATUS -ne 0 ]]; then
	exit "$STATUS"
fi
if [[ "$JSON" == "0" ]]; then
	echo "FRAME_GATE status=ok baseline=$BASELINE candidate=$CANDIDATE"
fi
