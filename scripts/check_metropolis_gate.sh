#!/usr/bin/env bash
# Evaluate a recorded Metropolis gate (G5) JSON against docs/68.
#
# With no arguments, selects the results under benchmarks/results/gate/ and
# evaluates them. A canonical `<scene>.json` is authoritative unless its
# top-level `status` is `insufficient` or unreadable; then the wrapper warns
# and falls through to timestamped `<scene>_*.json` results, preferring the
# newest `status=complete` file. If none is usable it exits 2 and lists the
# candidates.
#
# Arguments are forwarded to scripts/check_metropolis_gate.py, so an explicit
# run is:
#
#   ./scripts/check_metropolis_gate.sh \
#     --result benchmarks/results/gate/late_metropolis_v1.json \
#     --scene late_metropolis_v1
#
# `--json` selects the same results as a plain run and forwards the evaluator's
# `--json` for them: stdout is exactly one compact JSON object and nothing
# else. With one selected result it is the evaluator's object; with several it
# is the evaluator's summary whose `results[]` keeps one entry per file in
# selection order (`late_metropolis_v1` then `cohort_1m_v1`), each with a
# base-name `file`, `scene`, `status`, and `checks[]`. No absolute paths,
# timestamps, or host data. Exit codes are unchanged: 0 pass, 1 fail, 2
# insufficient/bad input (the worst evaluated status wins). With explicit
# arguments, `--json` is forwarded to the evaluator as before.
#
# Strict arguments: `--json` may be given once and takes no value. Duplicate
# singleton flags (`--json`, `--self-test`, `--scene`, `--report`,
# `--require-hardware`), `--json=VALUE`, unknown flags, and extra positionals
# exit 2 with one bounded line on stderr (plus the evaluator's usage object on
# stdout when `--json` was requested).
#
# `--self-test` runs the result-selection regression fixtures plus deterministic
# `--json` pass-through fixtures (pass, fail, insufficient, and two selected
# files) instead of forwarding to the evaluator. It prints
# `GATE_RESULT_SELECTION_SELFTEST cases=N status=ok` and
# `GATE_RESULT_JSON_SELFTEST cases=N status=ok`. Evaluator fixtures remain
# available as `./scripts/check_metropolis_gate.py --self-test`.
#
# Env:
#   GATE_DIR          result directory (default benchmarks/results/gate)
#   REQUIRE_HARDWARE  1 adds --require-hardware (non-reference rig fails)
#   GATE_REPORT       write the evaluator report to this path
#
# The evaluator is measurement-free. It does not substitute for a recorded
# reference-hardware C1/C2 run and is intentionally not wired into check.sh's
# evaluator step. The selection self-test is measurement-free and needs no
# Godot or display.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="${BASH_SOURCE[0]}"
PY="$ROOT/scripts/check_metropolis_gate.py"
GATE_DIR="${GATE_DIR:-$ROOT/benchmarks/results/gate}"

if [[ ! -f "$PY" ]]; then
	echo "check_metropolis_gate: missing $PY" >&2
	exit 2
fi

shopt -s nullglob

# Print "insufficient", "unreadable", another status string, or "" for a valid
# dict with no string status. The status decides whether a canonical file is
# authoritative or should fall through to timestamped candidates.
parse_status() {
	python3 - "$1" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        document = json.load(handle)
except (OSError, ValueError):
    print("unreadable")
else:
    if not isinstance(document, dict):
        print("unreadable")
    else:
        status = document.get("status")
        print(status if isinstance(status, str) else "")
PY
}

pick_newest() {
	local latest=""
	local candidate
	for candidate in "$@"; do
		if [[ -z "$latest" || "$candidate" -nt "$latest" ]]; then
			latest="$candidate"
		fi
	done
	printf '%s\n' "$latest"
}

# Select one scene's result path on stdout. Return 0 with a path, 1 when no
# candidate exists at all, or 2 when candidates exist but none is usable.
select_scene() {
	local scene="$1"
	local canonical="$GATE_DIR/$scene.json"
	local canonical_status=""
	local candidate status
	local -a complete=()
	local -a usable=()
	local -a rejected=()

	if [[ -f "$canonical" ]]; then
		canonical_status="$(parse_status "$canonical")"
		if [[ "$canonical_status" != "insufficient" && "$canonical_status" != "unreadable" ]]; then
			printf '%s\n' "$canonical"
			return 0
		fi
		echo "check_metropolis_gate: warning: $canonical is ${canonical_status}; ignoring it and scanning ${scene}_*.json" >&2
		rejected+=("$canonical (status=${canonical_status})")
	fi

	for candidate in "$GATE_DIR/${scene}_"*.json; do
		[[ -f "$candidate" ]] || continue
		status="$(parse_status "$candidate")"
		if [[ "$status" == "insufficient" || "$status" == "unreadable" ]]; then
			rejected+=("$candidate (status=${status})")
			continue
		fi
		usable+=("$candidate")
		if [[ "$status" == "complete" ]]; then
			complete+=("$candidate")
		fi
	done

	local selected=""
	if [[ ${#complete[@]} -gt 0 ]]; then
		selected="$(pick_newest "${complete[@]}")"
	elif [[ ${#usable[@]} -gt 0 ]]; then
		selected="$(pick_newest "${usable[@]}")"
	fi

	if [[ -n "$selected" ]]; then
		printf '%s\n' "$selected"
		return 0
	fi

	if [[ ${#rejected[@]} -eq 0 ]]; then
		return 1
	fi

	echo "check_metropolis_gate: no usable $scene result in $GATE_DIR" >&2
	echo "Candidates exist but none is usable (status=insufficient or unreadable):" >&2
	printf '  %s\n' "${rejected[@]}" >&2
	return 2
}

# --- strict CLI ------------------------------------------------------------

JSON=0
SELF_TEST=0
PASSTHROUGH=()
SEEN_SCENE=0
SEEN_REPORT=0
SEEN_REQUIRE_HARDWARE=0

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

# One bounded usage error. When --json was requested, stdout carries the same
# object shape as the evaluator's usage error so a JSON consumer never parses
# text; stderr always gets the bounded line.
cli_error() {
	local message
	message="$(bounded "$1" 240)"
	echo "check_metropolis_gate: $message" >&2
	if (( JSON_HINT )); then
		MESSAGE="$message" python3 - <<'PY'
import json
import os

message = " ".join(os.environ["MESSAGE"].split())
print(
    json.dumps(
        {
            "code": "metropolis_gate.usage",
            "error": message,
            "status": "error",
        },
        ensure_ascii=True,
        separators=(",", ":"),
        sort_keys=True,
    )
)
PY
	fi
	exit 2
}

JSON_HINT=0
for argument in "$@"; do
	case "$argument" in
		--json | --json=*) JSON_HINT=1 ;;
	esac
done

while [[ ${#} -gt 0 ]]; do
	case "$1" in
		--json)
			(( JSON )) && cli_error "duplicate --json"
			JSON=1
			shift
			;;
		--json=*) cli_error "--json does not take a value" ;;
		--self-test)
			(( SELF_TEST )) && cli_error "duplicate --self-test"
			SELF_TEST=1
			shift
			;;
		--self-test=*) cli_error "--self-test does not take a value" ;;
		--result)
			[[ ${#} -ge 2 ]] || cli_error "--result needs a path"
			PASSTHROUGH+=(--result "$2")
			shift 2
			;;
		--result=*)
			PASSTHROUGH+=(--result "${1#--result=}")
			shift
			;;
		--scene)
			(( SEEN_SCENE )) && cli_error "duplicate --scene"
			SEEN_SCENE=1
			[[ ${#} -ge 2 ]] || cli_error "--scene needs a value"
			PASSTHROUGH+=(--scene "$2")
			shift 2
			;;
		--scene=*)
			(( SEEN_SCENE )) && cli_error "duplicate --scene"
			SEEN_SCENE=1
			PASSTHROUGH+=(--scene "${1#--scene=}")
			shift
			;;
		--report)
			(( SEEN_REPORT )) && cli_error "duplicate --report"
			SEEN_REPORT=1
			[[ ${#} -ge 2 ]] || cli_error "--report needs a path"
			PASSTHROUGH+=(--report "$2")
			shift 2
			;;
		--report=*)
			(( SEEN_REPORT )) && cli_error "duplicate --report"
			SEEN_REPORT=1
			PASSTHROUGH+=(--report "${1#--report=}")
			shift
			;;
		--require-hardware)
			(( SEEN_REQUIRE_HARDWARE )) && cli_error "duplicate --require-hardware"
			SEEN_REQUIRE_HARDWARE=1
			PASSTHROUGH+=(--require-hardware)
			shift
			;;
		-h | --help)
			PASSTHROUGH+=("$1")
			shift
			;;
		-*) cli_error "unknown argument: $1" ;;
		*) cli_error "unexpected positional argument: $1" ;;
	esac
done

run_self_test() {
	local GATE_DIR
	GATE_DIR="$(mktemp -d)"
	trap 'rm -rf "$GATE_DIR"' RETURN

	local cases=0
	local failures=0
	local fixture="$GATE_DIR/fixtures"

	reset_fixture() {
		rm -rf "$fixture"
		mkdir -p "$fixture"
	}

	write_fixture() {
		printf '%s\n' "$2" >"$fixture/$1"
	}

	check_selection() {
		local name="$1"
		local expected="$2"
		local selected="" rc=0
		cases=$((cases + 1))
		if selected="$(GATE_DIR="$fixture" select_scene late_metropolis_v1 2>/dev/null)"; then
			rc=0
		else
			rc=$?
		fi
		if [[ "$rc" -ne 0 ]]; then
			echo "GATE_RESULT_SELECTION_SELFTEST_FAIL $name: expected exit 0, got $rc" >&2
			failures=$((failures + 1))
			return
		fi
		if [[ "$(basename "$selected")" != "$expected" ]]; then
			echo "GATE_RESULT_SELECTION_SELFTEST_FAIL $name: expected $expected, got $(basename "$selected")" >&2
			failures=$((failures + 1))
		fi
	}

	check_failure() {
		local name="$1"
		local expected_rc="$2"
		local expected_text="${3:-}"
		local selected="" rc=0
		local err="$GATE_DIR/selection.err"
		cases=$((cases + 1))
		if selected="$(GATE_DIR="$fixture" select_scene late_metropolis_v1 2>"$err")"; then
			rc=0
		else
			rc=$?
		fi
		if [[ "$rc" -ne "$expected_rc" ]]; then
			echo "GATE_RESULT_SELECTION_SELFTEST_FAIL $name: expected exit $expected_rc, got $rc" >&2
			failures=$((failures + 1))
		elif [[ -n "$expected_text" ]] && ! grep -Fq "$expected_text" "$err"; then
			echo "GATE_RESULT_SELECTION_SELFTEST_FAIL $name: candidate listing missing $expected_text" >&2
			failures=$((failures + 1))
		fi
	}

	# OPS1-02: a canonical insufficient file must not shadow a complete
	# timestamped result.
	reset_fixture
	write_fixture late_metropolis_v1.json '{"status":"insufficient"}'
	write_fixture late_metropolis_v1_20260102.json '{"status":"complete"}'
	touch -t 202601010000 "$fixture/late_metropolis_v1.json"
	touch -t 202601020000 "$fixture/late_metropolis_v1_20260102.json"
	check_selection canonical_insufficient_newer_complete late_metropolis_v1_20260102.json

	# No complete timestamped fallback: fail closed and list candidates.
	reset_fixture
	write_fixture late_metropolis_v1.json '{"status":"insufficient"}'
	write_fixture late_metropolis_v1_20260104.json '{"status":"insufficient"}'
	touch -t 202601030000 "$fixture/late_metropolis_v1.json"
	touch -t 202601040000 "$fixture/late_metropolis_v1_20260104.json"
	check_failure canonical_insufficient_no_complete 2 late_metropolis_v1_20260104.json

	# Canonical insufficient and no timestamped candidates also fails closed.
	reset_fixture
	write_fixture late_metropolis_v1.json '{"status":"insufficient"}'
	check_failure canonical_insufficient_no_candidates 2 late_metropolis_v1.json

	# A complete canonical file stays authoritative over newer timestamped
	# complete artifacts.
	reset_fixture
	write_fixture late_metropolis_v1.json '{"status":"complete"}'
	write_fixture late_metropolis_v1_20260102.json '{"status":"complete"}'
	touch -t 202601010000 "$fixture/late_metropolis_v1.json"
	touch -t 202601020000 "$fixture/late_metropolis_v1_20260102.json"
	check_selection canonical_complete_authoritative late_metropolis_v1.json

	# Timestamped selection prefers a complete result over a newer incomplete
	# one, then the newest complete result.
	reset_fixture
	write_fixture late_metropolis_v1_20260101.json '{"status":"complete"}'
	write_fixture late_metropolis_v1_20260103.json '{"status":"insufficient"}'
	write_fixture late_metropolis_v1_20260102.json '{"status":"complete"}'
	touch -t 202601010000 "$fixture/late_metropolis_v1_20260101.json"
	touch -t 202601030000 "$fixture/late_metropolis_v1_20260103.json"
	touch -t 202601020000 "$fixture/late_metropolis_v1_20260102.json"
	check_selection timestamped_prefers_complete late_metropolis_v1_20260102.json

	# An unreadable canonical file falls through to a complete timestamped
	# result.
	reset_fixture
	write_fixture late_metropolis_v1.json 'not json'
	write_fixture late_metropolis_v1_20260105.json '{"status":"complete"}'
	check_selection unreadable_canonical_falls_through late_metropolis_v1_20260105.json

	# No candidates at all is "not found" (the wrapper prints its usage and
	# exits 2); it is not a usable-result failure.
	reset_fixture
	check_failure no_candidates 1

	# End-to-end: the wrapper itself exits 2 for canonical insufficient plus no
	# usable timestamped result.
	reset_fixture
	write_fixture late_metropolis_v1.json '{"status":"insufficient"}'
	write_fixture late_metropolis_v1_20260106.json '{"status":"insufficient"}'
	cases=$((cases + 1))
	set +e
	GATE_DIR="$fixture" "$SELF" >/dev/null 2>&1
	rc=$?
	set -e
	if [[ "$rc" -ne 2 ]]; then
		echo "GATE_RESULT_SELECTION_SELFTEST_FAIL wrapper_fail_closed: expected exit 2, got $rc" >&2
		failures=$((failures + 1))
	fi

	# --- --json pass-through -----------------------------------------------
	local json_cases=0
	local json_failures=0

	# Invoke the wrapper's selection mode with --json over the current
	# fixture directory and assert one canonical object, the expected exit
	# code and status, base-name files in selection order, and no stderr.
	check_json() {
		local name="$1"
		local expected_rc="$2"
		local expected_status="$3"
		local expected_files="$4"
		local out="$GATE_DIR/json.out"
		local err="$GATE_DIR/json.err"
		local rc=0
		json_cases=$((json_cases + 1))
		set +e
		GATE_DIR="$fixture" "$SELF" --json >"$out" 2>"$err"
		rc=$?
		set -e
		if [[ "$rc" -ne "$expected_rc" ]]; then
			echo "GATE_RESULT_JSON_SELFTEST_FAIL $name: expected exit $expected_rc, got $rc" >&2
			json_failures=$((json_failures + 1))
			return
		fi
		if ! OUT="$out" ERR="$err" EXPECT_STATUS="$expected_status" \
			EXPECT_FILES="$expected_files" FIXTURE="$fixture" python3 - <<'PY'
import json
import os
import sys

with open(os.environ["OUT"], encoding="utf-8") as handle:
    raw = handle.read()
with open(os.environ["ERR"], encoding="utf-8") as handle:
    err = handle.read()

problems = []
try:
    document = json.loads(raw)
except json.JSONDecodeError:
    document = None
    problems.append("stdout is not JSON")
if not isinstance(document, dict):
    problems.append("stdout is not one JSON object")
    document = {}
if document.get("status") != os.environ["EXPECT_STATUS"]:
    problems.append(
        f"status {document.get('status')!r} != {os.environ['EXPECT_STATUS']!r}"
    )
files = [
    entry.get("file")
    for entry in document.get("results", [])
    if isinstance(entry, dict)
]
expected = os.environ["EXPECT_FILES"].split()
if files != expected:
    problems.append(f"results files {files!r} != {expected!r}")
canonical = (
    json.dumps(document, ensure_ascii=True, sort_keys=True, separators=(",", ":"))
    + "\n"
)
if raw != canonical:
    problems.append("stdout is not one canonical compact line")
if os.environ["FIXTURE"] in raw:
    problems.append("absolute path leaked")
if err:
    problems.append(f"unexpected stderr {err!r}")
if problems:
    print("; ".join(problems), file=sys.stderr)
    sys.exit(1)
PY
		then
			echo "GATE_RESULT_JSON_SELFTEST_FAIL $name: output contract" >&2
			json_failures=$((json_failures + 1))
		fi
	}

	local passing='{"status":"complete","scene":"cohort_1m_v1","settings":"headless_1hz_v1","route":"cohort_3600_ticks_v1","runs":3,"duration_s":3600,"warmup_s":0,"headless":true,"hardware":{"cpu_cores":8,"cpu_threads":16,"ram_gb":32},"results":{"cohort_tick_ms_p99":8.1,"full_tick_ms_p99":40.0,"save_ms":100.0,"save_size_mb":10.0}}'
	local failing='{"status":"complete","scene":"cohort_1m_v1","settings":"headless_1hz_v1","route":"cohort_3600_ticks_v1","runs":3,"duration_s":3600,"warmup_s":0,"headless":true,"hardware":{"cpu_cores":8,"cpu_threads":16,"ram_gb":32},"results":{"cohort_tick_ms_p99":12.0,"full_tick_ms_p99":40.0,"save_ms":100.0,"save_size_mb":10.0}}'

	# One selected file: the evaluator's own object, exit 0.
	reset_fixture
	write_fixture cohort_1m_v1.json "$passing"
	check_json json_pass 0 pass cohort_1m_v1.json

	# One selected file with a failed check: same object, exit 1.
	reset_fixture
	write_fixture cohort_1m_v1.json "$failing"
	check_json json_fail 1 fail cohort_1m_v1.json

	# A selected file that evaluates as insufficient: one object, exit 2.
	reset_fixture
	write_fixture cohort_1m_v1.json '{"status":"complete","scene":"cohort_1m_v1"}'
	check_json json_insufficient 2 insufficient cohort_1m_v1.json

	# Two selected files: one object with per-file entries in selection order;
	# the worst status wins (late fails while cohort passes).
	reset_fixture
	write_fixture late_metropolis_v1.json '{"status":"complete","scene":"late_metropolis_v1","headless":true,"results":{"fps_avg":31.4}}'
	write_fixture cohort_1m_v1.json "$passing"
	check_json json_multiple 1 fail "late_metropolis_v1.json cohort_1m_v1.json"

	if [[ "$failures" -ne 0 ]]; then
		echo "GATE_RESULT_SELECTION_SELFTEST cases=$cases failures=$failures status=failed"
	else
		echo "GATE_RESULT_SELECTION_SELFTEST cases=$cases status=ok"
	fi
	if [[ "$json_failures" -ne 0 ]]; then
		echo "GATE_RESULT_JSON_SELFTEST cases=$json_cases failures=$json_failures status=failed"
	else
		echo "GATE_RESULT_JSON_SELFTEST cases=$json_cases status=ok"
	fi
	if [[ "$failures" -ne 0 || "$json_failures" -ne 0 ]]; then
		return 1
	fi
	return 0
}

if (( SELF_TEST )); then
	if (( JSON )); then
		cli_error "--json cannot be combined with --self-test"
	fi
	if [[ ${#PASSTHROUGH[@]} -gt 0 ]]; then
		cli_error "--self-test takes no other arguments"
	fi
	if run_self_test; then
		exit 0
	fi
	exit 1
fi

if [[ ${#PASSTHROUGH[@]} -gt 0 ]]; then
	if (( JSON )); then
		exec python3 "$PY" --json "${PASSTHROUGH[@]}"
	fi
	exec python3 "$PY" "${PASSTHROUGH[@]}"
fi

ARGS=()
FOUND=0
for SCENE in late_metropolis_v1 cohort_1m_v1; do
	if SELECTED="$(select_scene "$SCENE")"; then
		ARGS+=(--result "$SELECTED")
		FOUND=$((FOUND + 1))
	else
		RC=$?
		if [[ "$RC" -eq 2 ]]; then
			exit 2
		fi
	fi
done

if [[ "$FOUND" -eq 0 ]]; then
	cat >&2 <<EOF
check_metropolis_gate: no gate result found in $GATE_DIR
Expected:
  $GATE_DIR/late_metropolis_v1.json
  $GATE_DIR/cohort_1m_v1.json
Run the reference-hardware gate first (see docs/68 §6 and §10), or pass
--result PATH explicitly. No reference-hardware result exists in the repository.
EOF
	exit 2
fi

if [[ "${REQUIRE_HARDWARE:-0}" == "1" ]]; then
	ARGS+=(--require-hardware)
fi
if [[ -n "${GATE_REPORT:-}" ]]; then
	ARGS+=(--report "$GATE_REPORT")
fi
if (( JSON )); then
	ARGS+=(--json)
fi

exec python3 "$PY" "${ARGS[@]}"
