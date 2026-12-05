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
# `--self-test` runs the result-selection regression fixtures instead of
# forwarding to the evaluator. Evaluator fixtures remain available as
# `./scripts/check_metropolis_gate.py --self-test`.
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

	if [[ "$failures" -ne 0 ]]; then
		echo "GATE_RESULT_SELECTION_SELFTEST cases=$cases failures=$failures status=failed"
		return 1
	fi
	echo "GATE_RESULT_SELECTION_SELFTEST cases=$cases status=ok"
	return 0
}

if [[ "${1:-}" == "--self-test" ]]; then
	if run_self_test; then
		exit 0
	else
		exit $?
	fi
fi

if [[ ${#} -gt 0 ]]; then
	exec python3 "$PY" "$@"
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

exec python3 "$PY" "${ARGS[@]}"
