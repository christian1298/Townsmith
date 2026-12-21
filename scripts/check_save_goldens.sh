#!/usr/bin/env bash
# Committed save-compatibility goldens (docs/75 §7.4).
#
#   ./scripts/check_save_goldens.sh          # cargo output + SAVE_GOLDEN_SMOKE marker
#   ./scripts/check_save_goldens.sh --json   # one compact deterministic JSON object
#   ./scripts/check_save_goldens.sh --self-test
#
# The default output and exit codes are unchanged: cargo test output is printed,
# a missing/failed SAVE_GOLDEN marker exits 1, and a cargo failure exits with
# cargo's status. With --json, cargo output is not echoed; stdout gets exactly
# one bounded JSON summary/error object.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$ROOT/scripts/check_save_goldens.sh"
cd "$ROOT"

sanitize_detail() {
	local raw="$1" max="${2:-512}"
	printf '%s' "$raw" | python3 -c '
import re, sys
text = sys.stdin.read()
root = sys.argv[1]
if root:
    text = text.replace(root, ".")
text = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", text)
text = " ".join(text.split())
limit = int(sys.argv[2])
if len(text) > limit:
    if limit > 3:
        text = "..." + text[-(limit - 3):]
    else:
        text = text[:limit]
sys.stdout.write(text)
' "$ROOT" "$max"
}

emit_json() {
	local status="$1" tests="$2" passed="$3" failed="$4" files="$5" roundtrip="$6" exit_code="$7" error="$8"
	python3 - "$status" "$tests" "$passed" "$failed" "$files" "$roundtrip" "$exit_code" "$error" <<'PY'
import json, sys
status, tests, passed, failed, files, roundtrip, exit_code, error = sys.argv[1:9]
doc = {
    "schema": 1,
    "check": "save_goldens",
    "status": status,
    "tests": int(tests),
    "passed": int(passed),
    "failed": int(failed),
    "results": int(passed) + int(failed),
    "goldens": int(files),
    "files": int(files),
    "roundtrip": int(roundtrip),
    "exit_code": int(exit_code),
    "error": error if error else None,
}
print(json.dumps(doc, separators=(",", ":"), sort_keys=True, ensure_ascii=True))
PY
}

# --- self-test -------------------------------------------------------------

self_test() {
	local tmp cases=0
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-save-goldens-selftest.XXXXXX")"
	SELFTEST_DIR="$tmp"
	trap 'rm -rf "${SELFTEST_DIR:-}"' EXIT

	mkdir -p "$tmp/bin" "$tmp/no-cargo"
	cat >"$tmp/bin/cargo" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
mode="${CARGO_STUB_MODE:-pass}"
case "$mode" in
pass)
	echo "running 1 test"
	echo "SAVE_GOLDEN files=4 roundtrip=4 status=ok"
	echo "test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 2 filtered out; finished in 0.00s"
	;;
failed-marker)
	echo "running 1 test"
	echo "SAVE_GOLDEN files=4 roundtrip=4 status=failed"
	echo "test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 2 filtered out; finished in 0.00s"
	;;
missing-marker)
	echo "running 1 test"
	echo "test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 2 filtered out; finished in 0.00s"
	;;
command-error)
	printf 'error: fixture compare failed at %s/benchmarks/saves/v1_base_only.json\n' "$PWD"
	printf '  padded detail '
	printf 'x%.0s' {1..1200}
	printf '\n\tsecond line\x1b[31m\n'
	echo "test result: FAILED. 0 passed; 1 failed; 0 ignored; 0 measured; 2 filtered out; finished in 0.00s"
	exit 101
	;;
*)
	echo "unknown CARGO_STUB_MODE=$mode" >&2
	exit 2
	;;
esac
STUB
	chmod +x "$tmp/bin/cargo"
	for tool in bash dirname grep tail python3; do
		ln -s "$(command -v "$tool")" "$tmp/no-cargo/$tool"
	done

	local out err rc
	fail() {
		echo "SAVE_GOLDEN_SELFTEST status=error case=$1 expected=$2 got=$3" >&2
		exit 1
	}
	expect_rc() {
		local label="$1" want="$2" got="$3"
		[[ "$got" -eq "$want" ]] || fail "$label" "exit $want" "exit $got"
	}
	run_script() {
		local bin="$1" mode="$2"
		shift 2
		rc=0
		out="$(PATH="$bin:$PATH" CARGO_STUB_MODE="$mode" "$SELF" "$@" 2>"$tmp/err")" || rc=$?
		err="$(cat "$tmp/err")"
	}

	# 1. Default text pass output is unchanged byte-for-byte.
	run_script "$tmp/bin" pass
	expect_rc default-pass-exit 0 "$rc"
	[[ -z "$err" ]] || fail default-pass-stderr "empty stderr" "$err"
	local expected
	expected=$'running 1 test\nSAVE_GOLDEN files=4 roundtrip=4 status=ok\ntest result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 2 filtered out; finished in 0.00s\nSAVE_GOLDEN_SMOKE status=ok'
	[[ "$out" == "$expected" ]] || fail default-pass-output "unchanged text output" "$out"
	cases=$((cases + 1))

	# 2. JSON pass: single compact deterministic one-line object.
	run_script "$tmp/bin" pass --json
	expect_rc pass-json-exit 0 "$rc"
	[[ -z "$err" ]] || fail pass-json-stderr "empty stderr" "$err"
	[[ "$out" != *$'\n'* ]] || fail pass-json-lines "one line" "$out"
	[[ "$out" != *"running 1 test"* ]] || fail pass-json-echo "no cargo output" "$out"
	python3 - "$out" <<'PY' || fail pass-json-schema "ok JSON summary" "$out"
import json, sys
raw = sys.argv[1]
doc = json.loads(raw)
assert raw == json.dumps(doc, separators=(",", ":"), sort_keys=True), raw
assert doc["schema"] == 1, doc
assert doc["check"] == "save_goldens", doc
assert doc["status"] == "ok", doc
assert doc["tests"] == 1 and doc["passed"] == 1 and doc["failed"] == 0, doc
assert doc["results"] == 1, doc
assert doc["goldens"] == 4 and doc["files"] == 4 and doc["roundtrip"] == 4, doc
assert doc["exit_code"] == 0 and doc["error"] is None, doc
PY
	local pass_json="$out"
	run_script "$tmp/bin" pass --json
	expect_rc pass-json-repeat-exit 0 "$rc"
	[[ "$out" == "$pass_json" ]] || fail pass-json-deterministic "identical repeated JSON" "$out"
	cases=$((cases + 1))

	# 3. Failing marker: JSON failure object and exit 1; default text unchanged.
	run_script "$tmp/bin" failed-marker --json
	expect_rc failed-marker-json-exit 1 "$rc"
	[[ -z "$err" ]] || fail failed-marker-json-stderr "empty stderr" "$err"
	python3 - "$out" <<'PY' || fail failed-marker-json "failed marker JSON" "$out"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "failed", doc
assert doc["files"] == 4 and doc["roundtrip"] == 4, doc
assert doc["exit_code"] == 1, doc
assert isinstance(doc["error"], str) and 0 < len(doc["error"]) <= 512, doc
PY
	run_script "$tmp/bin" failed-marker
	expect_rc failed-marker-text-exit 1 "$rc"
	[[ "$out" == *"SAVE_GOLDEN files=4 roundtrip=4 status=failed"* ]] ||
		fail failed-marker-text-stdout "cargo output preserved" "$out"
	[[ "$err" == "Save goldens failed: SAVE_GOLDEN files=4 roundtrip=4 status=failed" ]] ||
		fail failed-marker-text-stderr "unchanged failure stderr" "$err"
	cases=$((cases + 1))

	# 4. Missing marker: JSON failure object and exit 1; default text unchanged.
	run_script "$tmp/bin" missing-marker --json
	expect_rc missing-marker-json-exit 1 "$rc"
	[[ -z "$err" ]] || fail missing-marker-json-stderr "empty stderr" "$err"
	python3 - "$out" <<'PY' || fail missing-marker-json "missing marker JSON" "$out"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "failed", doc
assert doc["files"] == 0 and doc["roundtrip"] == 0, doc
assert doc["exit_code"] == 1, doc
assert isinstance(doc["error"], str) and 0 < len(doc["error"]) <= 512, doc
PY
	run_script "$tmp/bin" missing-marker
	expect_rc missing-marker-text-exit 1 "$rc"
	[[ "$err" == "Save goldens failed: no marker" ]] ||
		fail missing-marker-text-stderr "unchanged missing-marker stderr" "$err"
	cases=$((cases + 1))

	# 5. Command failure: JSON error preserves cargo exit code, bounded detail.
	run_script "$tmp/bin" command-error --json
	expect_rc command-error-json-exit 101 "$rc"
	[[ -z "$err" ]] || fail command-error-json-stderr "empty stderr" "$err"
	python3 - "$out" "$ROOT" <<'PY' || fail command-error-json "bounded command error JSON" "$out"
import json, sys
raw, root = sys.argv[1], sys.argv[2]
doc = json.loads(raw)
assert doc["status"] == "error", doc
assert doc["exit_code"] == 101, doc
assert doc["tests"] == 1 and doc["passed"] == 0 and doc["failed"] == 1, doc
assert doc["results"] == 1, doc
assert doc["files"] == 0 and doc["roundtrip"] == 0, doc
err = doc["error"]
assert isinstance(err, str) and 0 < len(err) <= 512, doc
assert "\n" not in err and "\t" not in err and "\x1b" not in err, doc
assert root not in err, doc
assert err.startswith("cargo test exited with status 101"), doc
PY
	local error_json="$out"
	run_script "$tmp/bin" command-error --json
	expect_rc command-error-json-repeat-exit 101 "$rc"
	[[ "$out" == "$error_json" ]] || fail command-error-deterministic "identical repeated error JSON" "$out"
	run_script "$tmp/bin" command-error
	expect_rc command-error-text-exit 101 "$rc"
	[[ -z "$out" && -z "$err" ]] ||
		fail command-error-text "default failure output unchanged" "stdout=$out stderr=$err"
	cases=$((cases + 1))

	# 6. Missing cargo (command/IO error) still yields JSON and exit 127.
	rc=0
	out="$(PATH="$tmp/no-cargo" CARGO_STUB_MODE=pass "$SELF" --json 2>"$tmp/err")" || rc=$?
	err="$(cat "$tmp/err")"
	expect_rc missing-cargo-exit 127 "$rc"
	[[ -z "$err" ]] || fail missing-cargo-stderr "empty stderr" "$err"
	python3 - "$out" <<'PY' || fail missing-cargo-json "missing cargo error JSON" "$out"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "error", doc
assert doc["exit_code"] == 127, doc
assert isinstance(doc["error"], str) and 0 < len(doc["error"]) <= 512, doc
PY
	cases=$((cases + 1))

	# 7. Strict CLI parsing rejects malformed flags/positionals with exit 2.
	run_script "$tmp/bin" pass --json=1
	expect_rc json-equals-exit 2 "$rc"
	[[ -z "$out" ]] || fail json-equals-stdout "empty stdout" "$out"
	[[ -n "$err" ]] || fail json-equals-stderr "usage error on stderr" "$err"

	run_script "$tmp/bin" pass --json --json
	expect_rc duplicate-json-exit 2 "$rc"
	[[ -n "$err" ]] || fail duplicate-json-stderr "usage error on stderr" "$err"
	python3 - "$out" <<'PY' || fail duplicate-json-error "usage JSON error" "$out"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "error" and doc["exit_code"] == 2, doc
assert "duplicate" in doc["error"], doc
PY

	run_script "$tmp/bin" pass --bogus
	expect_rc unknown-flag-exit 2 "$rc"
	[[ -z "$out" ]] || fail unknown-flag-stdout "empty stdout" "$out"
	[[ -n "$err" ]] || fail unknown-flag-stderr "usage error on stderr" "$err"

	run_script "$tmp/bin" pass --json --bogus
	expect_rc unknown-flag-json-exit 2 "$rc"
	python3 - "$out" <<'PY' || fail unknown-flag-json "usage JSON error" "$out"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "error" and doc["exit_code"] == 2, doc
assert "unknown" in doc["error"], doc
PY

	run_script "$tmp/bin" pass stray
	expect_rc stray-exit 2 "$rc"
	[[ -z "$out" ]] || fail stray-stdout "empty stdout" "$out"
	[[ -n "$err" ]] || fail stray-stderr "usage error on stderr" "$err"

	run_script "$tmp/bin" pass --json stray
	expect_rc stray-json-exit 2 "$rc"
	python3 - "$out" <<'PY' || fail stray-json "usage JSON error" "$out"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "error" and doc["exit_code"] == 2, doc
assert "unexpected argument" in doc["error"], doc
PY
	cases=$((cases + 1))

	echo "SAVE_GOLDEN_SELFTEST status=ok cases=$cases"
}

# --- strict CLI ------------------------------------------------------------

JSON=0
SELF_TEST=0
JSON_REQUESTED=0
for arg in "$@"; do
	if [[ "$arg" == "--json" ]]; then
		JSON_REQUESTED=1
	fi
done

usage_error() {
	local message="$1"
	echo "check_save_goldens: $message" >&2
	if [[ "$JSON_REQUESTED" -eq 1 ]]; then
		local bounded
		bounded="$(sanitize_detail "$message" 512)"
		emit_json error 0 0 0 0 0 2 "$bounded"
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
	--json=*|--self-test=*)
		usage_error "flag does not take a value: $arg"
		;;
	-*)
		usage_error "unknown option: $arg"
		;;
	*)
		usage_error "unexpected argument: $arg"
		;;
	esac
done

if [[ "$SELF_TEST" -eq 1 ]]; then
	if [[ "$JSON" -eq 1 || "$#" -ne 1 ]]; then
		usage_error "--self-test cannot be combined with other arguments"
	fi
	self_test
	exit 0
fi

# --- default text mode (unchanged) -----------------------------------------

if [[ "$JSON" -eq 0 ]]; then
	OUTPUT="$(cargo test -p townsmith-server --test save_golden save_golden_matrix -- --nocapture 2>&1)"
	printf '%s\n' "$OUTPUT"

	LINE="$(grep "SAVE_GOLDEN " <<<"$OUTPUT" | tail -1 || true)"
	if [[ -z "$LINE" ]]; then
		echo "Save goldens failed: no marker" >&2
		exit 1
	fi
	if [[ "$LINE" != *"status=ok"* ]]; then
		echo "Save goldens failed: $LINE" >&2
		exit 1
	fi
	echo "SAVE_GOLDEN_SMOKE status=ok"
	exit 0
fi

# --- JSON mode -------------------------------------------------------------

CMD_RC=0
OUTPUT="$(cargo test -p townsmith-server --test save_golden save_golden_matrix -- --nocapture 2>&1)" || CMD_RC=$?

parse_test_counts() {
	local default_ok="$1"
	TEST_TOTAL=0
	TEST_PASSED=0
	TEST_FAILED=0
	TEST_IGNORED=0
	local result_line running_line
	local result_re='([0-9]+) passed; ([0-9]+) failed; ([0-9]+) ignored'
	result_line="$(grep -E '^test result: (ok|FAILED)\.' <<<"$OUTPUT" | tail -1 || true)"
	if [[ -n "$result_line" && "$result_line" =~ $result_re ]]; then
		TEST_PASSED="${BASH_REMATCH[1]}"
		TEST_FAILED="${BASH_REMATCH[2]}"
		TEST_IGNORED="${BASH_REMATCH[3]}"
		running_line="$(grep -E '^running [0-9]+ tests?$' <<<"$OUTPUT" | tail -1 || true)"
		if [[ -n "$running_line" && "$running_line" =~ ^running\ ([0-9]+)\ tests?$ ]]; then
			TEST_TOTAL="${BASH_REMATCH[1]}"
		else
			TEST_TOTAL=$((TEST_PASSED + TEST_FAILED + TEST_IGNORED))
		fi
	elif [[ "$default_ok" == "ok" ]]; then
		TEST_TOTAL=1
		TEST_PASSED=1
	elif [[ "$default_ok" == "failed" ]]; then
		TEST_TOTAL=1
		TEST_FAILED=1
	fi
}

if [[ "$CMD_RC" -ne 0 ]]; then
	parse_test_counts "error"
	DETAIL="$(sanitize_detail "$OUTPUT" 400)"
	if [[ -n "$DETAIL" ]]; then
		ERROR="cargo test exited with status $CMD_RC: $DETAIL"
	else
		ERROR="cargo test exited with status $CMD_RC"
	fi
	ERROR="$(sanitize_detail "$ERROR" 512)"
	emit_json error "$TEST_TOTAL" "$TEST_PASSED" "$TEST_FAILED" 0 0 "$CMD_RC" "$ERROR"
	exit "$CMD_RC"
fi

LINE="$(grep "SAVE_GOLDEN " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	parse_test_counts "error"
	emit_json failed "$TEST_TOTAL" "$TEST_PASSED" "$TEST_FAILED" 0 0 1 "no SAVE_GOLDEN marker in test output"
	exit 1
fi

FILES=0
ROUNDTRIP=0
if [[ "$LINE" =~ files=([0-9]+) ]]; then
	FILES="${BASH_REMATCH[1]}"
fi
if [[ "$LINE" =~ roundtrip=([0-9]+) ]]; then
	ROUNDTRIP="${BASH_REMATCH[1]}"
fi

if [[ "$LINE" != *"status=ok"* ]]; then
	parse_test_counts "failed"
	DETAIL="$(sanitize_detail "$LINE" 400)"
	ERROR="$(sanitize_detail "SAVE_GOLDEN marker missing status=ok: $DETAIL" 512)"
	emit_json failed "$TEST_TOTAL" "$TEST_PASSED" "$TEST_FAILED" "$FILES" "$ROUNDTRIP" 1 "$ERROR"
	exit 1
fi

parse_test_counts "ok"
emit_json ok "$TEST_TOTAL" "$TEST_PASSED" "$TEST_FAILED" "$FILES" "$ROUNDTRIP" 0 ""
exit 0
