#!/usr/bin/env bash
# Older-shape save migration fixture (docs/75 §7.5, docs/87 §4).
#
# Usage:
#   ./scripts/check_save_migration.sh             # cargo output + SAVE_MIGRATION_SMOKE marker
#   ./scripts/check_save_migration.sh --json      # one compact deterministic JSON object
#   ./scripts/check_save_migration.sh --self-test # temp fixture saves; never writes the repo
#
# Default text mode is unchanged: cargo output is echoed, a missing or non-ok
# SAVE_MIGRATION marker prints `Save migration failed: ...` to stderr and exits
# 1, and a cargo failure exits with cargo's status.
#
# --json suppresses the cargo transcript and prints exactly one compact JSON
# object on stdout:
#   success: {"status":"ok","cases":N,"migrations":N,"failures":0}
#   failure: {"status":"error","code":"<stable code>","message":"<bounded message>"}
# `cases` is the test count from the cargo test result line, `migrations` the
# sum of `migrated=N` in SAVE_MIGRATION markers, and `failures` the failed test
# count. Stable codes: invalid_arguments, cargo_unavailable, save.corrupt,
# save.unsupported_version, migration_failed. Error messages strip ANSI escapes,
# collapse whitespace, rewrite the repository root to `.`, and are capped at
# 512 characters. Exit codes match text mode (0, 1, cargo's status, or 2).
#
# Strict arguments: only no arguments, --json, or --self-test are accepted.
# --json=VALUE, --self-test=VALUE, duplicate flags, unknown flags, and stray
# positionals exit 2 with a bounded stderr message (and a JSON error object when
# an exact --json was supplied).
#
# --self-test copies the committed fixture saves into a temporary directory and
# exercises ok, unreadable input, an unknown future version, and a failed
# migration assertion, plus unchanged text failures and strict flags. It ends
# with `SAVE_MIGRATION_JSON_SELFTEST cases=N status=ok`.
#
# Test-only environment (used by --self-test; no effect on normal runs):
#   TOWNSMITH_SAVE_MIGRATION_FIXTURES
#     Fixture directory read by crates/server/tests/save_migration.rs instead
#     of benchmarks/saves. Internal; not a supported user option.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
cd "$ROOT"

# --- shared helpers --------------------------------------------------------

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

# Collapse whitespace, strip ANSI escapes, hide absolute paths, and bound.
# Repository, target, temp, and home roots become `.`; any other absolute path
# becomes `<path>` so a failure object never leaks a machine-specific path.
sanitize_detail() {
	local raw="$1" max="${2:-512}"
	printf '%s' "$raw" | python3 -c '
import re, sys
text = sys.stdin.read()
limit = int(sys.argv[1])
roots = [value for value in sys.argv[2:] if len(value) > 1]
for value in sorted(set(roots), key=len, reverse=True):
    text = text.replace(value, ".")
text = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", text)
text = re.sub(r"(?<![\w.])/(?:[A-Za-z0-9._+-]+/)+[A-Za-z0-9._+-]*", "<path>", text)
text = " ".join(text.split())
if len(text) > limit:
    if limit > 3:
        text = "..." + text[-(limit - 3):]
    else:
        text = text[:limit]
sys.stdout.write(text)
' "$max" "$ROOT" "${CARGO_TARGET_DIR:-}" "${TMPDIR:-}" "${HOME:-}"
}

emit_error() {
	local code="$1" message="$2"
	JSON_CODE="$code" JSON_MESSAGE="$message" python3 - <<'PY'
import json, os
print(json.dumps({
    "status": "error",
    "code": os.environ["JSON_CODE"],
    "message": os.environ["JSON_MESSAGE"],
}, separators=(",", ":"), ensure_ascii=True))
PY
}

# Stable failure code for a failed cargo run.
classify_failure() {
	local text="$1"
	case "$text" in
	*"UnsupportedVersion"* | *"unsupported server save format version"* | *"save.unsupported_version"*)
		printf '%s\n' save.unsupported_version
		;;
	*"cannot read fixture"* | *"Is a directory"*)
		printf '%s\n' save.corrupt
		;;
	*)
		printf '%s\n' migration_failed
		;;
	esac
}

# Parse counters from the captured cargo test output into CASES, MIGRATIONS,
# FAILURES. Missing fields fall back to the marker/exit status.
parse_output() {
	local result_line running_line passed=0 failed=0 ignored=0 number
	CASES=0
	MIGRATIONS=0
	FAILURES=0
	result_line="$(grep -E '^test result: (ok|FAILED)\.' <<<"$OUTPUT" | tail -1 || true)"
	if [[ -n "$result_line" ]]; then
		if [[ "$result_line" =~ ([0-9]+)\ passed\;\ ([0-9]+)\ failed\;\ ([0-9]+)\ ignored ]]; then
			passed="${BASH_REMATCH[1]}"
			failed="${BASH_REMATCH[2]}"
			ignored="${BASH_REMATCH[3]}"
		fi
		FAILURES="$failed"
		running_line="$(grep -E '^running [0-9]+ tests?$' <<<"$OUTPUT" | tail -1 || true)"
		if [[ "$running_line" =~ ^running\ ([0-9]+)\ tests?$ ]]; then
			CASES="${BASH_REMATCH[1]}"
		else
			CASES=$((passed + failed + ignored))
		fi
	fi
	while IFS= read -r number; do
		[[ -n "$number" ]] && MIGRATIONS=$((MIGRATIONS + number))
	done < <(grep -o 'migrated=[0-9]*' <<<"$OUTPUT" | cut -d= -f2 || true)
	if [[ "$CASES" -eq 0 && "$OUTPUT" == *"SAVE_MIGRATION "*"status=ok"* ]]; then
		CASES=1
	fi
	if [[ "$FAILURES" -eq 0 && "$CMD_RC" -ne 0 ]]; then
		FAILURES=1
	fi
}

# --- self-test -------------------------------------------------------------

self_test() {
	local tmp cases=0
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-save-migration-selftest.XXXXXX")"
	SELFTEST_DIR="$tmp"
	trap 'rm -rf "${SELFTEST_DIR:-}"' EXIT

	local fixtures="$ROOT/benchmarks/saves"
	local ok_dir="$tmp/ok"
	local unreadable_dir="$tmp/unreadable"
	local future_dir="$tmp/future"
	local assert_dir="$tmp/assert"
	mkdir -p "$ok_dir" "$unreadable_dir" "$future_dir" "$assert_dir"

	# ok: the committed fixture pair, unmodified.
	cp "$fixtures/migration_v1_min.json" "$fixtures/v1_optional_stores.json" "$ok_dir/"

	# unreadable input: the migration save path is a directory, so the fixture
	# read fails before any document is parsed.
	cp "$fixtures/v1_optional_stores.json" "$unreadable_dir/"
	mkdir "$unreadable_dir/migration_v1_min.json"

	# Unknown future outer version: both documents claim v99, so the derivation
	# check still holds and the loader is what fails closed.
	python3 - "$fixtures/migration_v1_min.json" "$future_dir/migration_v1_min.json" \
		"$fixtures/v1_optional_stores.json" "$future_dir/v1_optional_stores.json" <<'PY'
import json
import sys

for source, target in ((sys.argv[1], sys.argv[2]), (sys.argv[3], sys.argv[4])):
    with open(source, encoding="utf-8") as handle:
        doc = json.load(handle)
    doc["format_version"] = 99
    with open(target, "w", encoding="utf-8") as handle:
        json.dump(doc, handle, indent=2)
        handle.write("\n")
PY

	# Failed migration assertion: a consistent tick bump survives the derivation
	# check but no longer matches the pinned world checksum.
	python3 - "$fixtures/migration_v1_min.json" "$assert_dir/migration_v1_min.json" \
		"$fixtures/v1_optional_stores.json" "$assert_dir/v1_optional_stores.json" <<'PY'
import json
import sys

for source, target in ((sys.argv[1], sys.argv[2]), (sys.argv[3], sys.argv[4])):
    with open(source, encoding="utf-8") as handle:
        doc = json.load(handle)
    doc["tick"] = doc["tick"] + 1
    with open(target, "w", encoding="utf-8") as handle:
        json.dump(doc, handle, indent=2)
        handle.write("\n")
PY

	local out err rc
	fail() {
		echo "SAVE_MIGRATION_JSON_SELFTEST status=error case=$1 expected=$2 got=$3" >&2
		exit 1
	}
	expect_rc() {
		local label="$1" want="$2" got="$3"
		[[ "$got" -eq "$want" ]] || fail "$label" "exit $want" "exit $got"
	}
	run_script() {
		local dir="$1"
		shift
		rc=0
		out="$(TOWNSMITH_SAVE_MIGRATION_FIXTURES="$dir" "$SELF" "$@" 2>"$tmp/err")" || rc=$?
		err="$(cat "$tmp/err")"
	}
	expect_json_error() {
		local name="$1" code="$2"
		python3 - "$out" "$code" "$tmp" <<'PY' || fail "$name" "bounded $code error JSON" "$out"
import json
import re
import sys

raw, code, tmp = sys.argv[1], sys.argv[2], sys.argv[3]
doc = json.loads(raw)
assert set(doc) == {"status", "code", "message"}, doc
assert doc["status"] == "error", doc
assert doc["code"] == code, doc
message = doc["message"]
assert isinstance(message, str) and 0 < len(message) <= 512, doc
assert "\n" not in message and "\t" not in message and "\x1b" not in message, doc
assert tmp not in message, doc
assert not re.search(r"(?:^|\s)/", message), doc
PY
	}

	# 1. Default text pass: cargo transcript, migration marker, smoke marker last.
	run_script "$ok_dir"
	expect_rc text-ok-exit 0 "$rc"
	[[ -z "$err" ]] || fail text-ok-stderr "empty stderr" "$err"
	[[ "$out" == *"SAVE_MIGRATION file=migration_v1_min.json migrated=1 roundtrip=1 status=ok"* ]] ||
		fail text-ok-marker "migration marker" "$out"
	[[ "$(tail -1 <<<"$out")" == "SAVE_MIGRATION_SMOKE status=ok" ]] ||
		fail text-ok-tail "smoke marker last" "$out"
	cases=$((cases + 1))

	# 2. JSON pass: one exact compact object, no cargo transcript, deterministic.
	run_script "$ok_dir" --json
	expect_rc json-ok-exit 0 "$rc"
	[[ -z "$err" ]] || fail json-ok-stderr "empty stderr" "$err"
	[[ "$out" == '{"status":"ok","cases":1,"migrations":1,"failures":0}' ]] ||
		fail json-ok-output "exact summary" "$out"
	local first_json="$out"
	run_script "$ok_dir" --json
	expect_rc json-ok-repeat-exit 0 "$rc"
	[[ "$out" == "$first_json" ]] || fail json-ok-repeat "identical repeated JSON" "$out"
	cases=$((cases + 1))

	# 3. Unreadable input save: stable save.corrupt code, cargo's exit status.
	run_script "$unreadable_dir" --json
	expect_rc json-unreadable-exit 101 "$rc"
	expect_json_error json-unreadable save.corrupt
	cases=$((cases + 1))

	# 4. Unknown future outer version: stable save.unsupported_version code.
	run_script "$future_dir" --json
	expect_rc json-future-exit 101 "$rc"
	expect_json_error json-future save.unsupported_version
	cases=$((cases + 1))

	# 5. Failed migration assertion: stable migration_failed code.
	run_script "$assert_dir" --json
	expect_rc json-assertion-exit 101 "$rc"
	expect_json_error json-assertion migration_failed
	cases=$((cases + 1))

	# 6. Default text failure is unchanged: cargo's status, no transcript.
	run_script "$assert_dir"
	expect_rc text-assertion-exit 101 "$rc"
	[[ -z "$out" && -z "$err" ]] ||
		fail text-assertion "empty stdout and stderr" "stdout=$out stderr=$err"
	cases=$((cases + 1))

	# 7. Strict flags: exit 2 with bounded stderr; exact --json also gets JSON.
	run_script "$ok_dir" --json=1
	expect_rc args-json-value-exit 2 "$rc"
	[[ -z "$out" ]] || fail args-json-value-stdout "empty stdout" "$out"
	[[ -n "$err" ]] || fail args-json-value-stderr "usage error on stderr" "$err"
	run_script "$ok_dir" --json --json
	expect_rc args-duplicate-exit 2 "$rc"
	expect_json_error args-duplicate invalid_arguments
	run_script "$ok_dir" --bogus
	expect_rc args-unknown-exit 2 "$rc"
	[[ -z "$out" ]] || fail args-unknown-stdout "empty stdout" "$out"
	[[ -n "$err" ]] || fail args-unknown-stderr "usage error on stderr" "$err"
	cases=$((cases + 1))

	echo "SAVE_MIGRATION_JSON_SELFTEST cases=$cases status=ok"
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
	local message
	message="$(bounded "$1" 240)"
	echo "check_save_migration: $message" >&2
	if [[ "$JSON_REQUESTED" -eq 1 ]]; then
		emit_error invalid_arguments "$message"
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
	OUTPUT="$(cargo test -p townsmith-server --test save_migration save_migration_older_shape_defaults_the_stripped_store -- --nocapture 2>&1)"
	printf '%s\n' "$OUTPUT"
	LINE="$(grep "SAVE_MIGRATION " <<<"$OUTPUT" | tail -1 || true)"
	if [[ -z "$LINE" || "$LINE" != *"status=ok"* ]]; then
		echo "Save migration failed: ${LINE:-no marker}" >&2
		exit 1
	fi
	echo "SAVE_MIGRATION_SMOKE status=ok"
	exit 0
fi

# --- JSON mode -------------------------------------------------------------

CMD_RC=0
OUTPUT="$(cargo test -p townsmith-server --test save_migration save_migration_older_shape_defaults_the_stripped_store -- --nocapture 2>&1)" || CMD_RC=$?
parse_output

if [[ "$CMD_RC" -eq 127 ]]; then
	emit_error cargo_unavailable "cargo not found"
	exit 127
fi

if [[ "$CMD_RC" -ne 0 ]]; then
	CODE="$(classify_failure "$OUTPUT")"
	DETAIL="$(sanitize_detail "$OUTPUT" 400)"
	if [[ -n "$DETAIL" ]]; then
		MESSAGE="cargo test exited with status $CMD_RC: $DETAIL"
	else
		MESSAGE="cargo test exited with status $CMD_RC"
	fi
	emit_error "$CODE" "$(sanitize_detail "$MESSAGE" 512)"
	exit "$CMD_RC"
fi

LINE="$(grep "SAVE_MIGRATION " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	emit_error migration_failed "no SAVE_MIGRATION marker in test output"
	exit 1
fi
if [[ "$LINE" != *"status=ok"* ]]; then
	emit_error migration_failed "$(sanitize_detail "SAVE_MIGRATION marker missing status=ok: $LINE" 512)"
	exit 1
fi
if [[ "$FAILURES" -ne 0 ]]; then
	emit_error migration_failed "$(sanitize_detail "migration test reported $FAILURES failure(s)" 512)"
	exit 1
fi

printf '{"status":"ok","cases":%d,"migrations":%d,"failures":%d}\n' "$CASES" "$MIGRATIONS" "$FAILURES"
exit 0
