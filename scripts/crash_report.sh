#!/usr/bin/env bash
# Wrap a Godot run and capture a local crash/incident report.
#
# Usage:
#   GODOT=/path/to/godot ./scripts/crash_report.sh [godot args...]
#   GODOT=/path/to/godot ./scripts/crash_report.sh --out /tmp/incidents --headless
#   ./scripts/crash_report.sh --settings /path/settings.cfg [godot args...]
#   ./scripts/crash_report.sh --json --out /tmp/incidents -- --headless
#   ./scripts/crash_report.sh --self-test
#
# Every run tees stdout/stderr to crash_reports/logs/godot_<UTC>.log. A non-zero
# exit, including a signal recorded as 128+N, writes crash_reports/crash_<UTC>/
# with report.md, godot.log and environment.txt. The wrapper never uploads
# anything, never copies save contents, and returns the child's exit status so
# callers can gate on it. Reports are local only and gitignored.
#
# The `[privacy] crash_reports` setting (`off`, `ask`, `always`) gates the
# wrapper. `off` runs the child, writes no log or report, and prints
# `CRASH_CONSENT skipped=1 reason=off`. The settings path comes from
# `--settings`, then `TOWNSMITH_SETTINGS`, then the Godot user data directory.
#
# `--json` prints exactly one compact JSON object on stdout instead of the
# CRASH_REPORT markers; child output and diagnostics move to stderr. Stable key
# order:
#   {"status":"clean|captured|skipped","crash_id":null|"crash_<UTC>",
#    "crash_count":0|1,"exit":N,"signal":"none|TERM","reason":null|"off",
#    "files":[{"path":"<path relative to the report root>","bytes":N,
#    "sha256":"<hex>"}],"bytes":N,"manifest_sha256":"<hex>"|null}
# `files` is sorted by path, `bytes` is their total, and `manifest_sha256` is
# the SHA-256 of the sorted `path<TAB>sha256` lines (null when no file was
# produced). `crash_id` is the report directory name and no captured-at
# timestamp field is added; paths are relative to the report root, never
# absolute.
# Failures print one bounded object instead:
#   {"status":"error","code":"<stable code>","message":"<bounded>"}
# Stable codes: invalid_arguments (exit 2), godot_missing (127), internal_error.
# Arguments are strict: duplicate wrapper flags, `--json=VALUE`, and, in
# `--json` mode, unknown flags or stray positionals exit 2. Without `--json`,
# unrecognized arguments still pass through to Godot as before; in `--json`
# mode pass Godot arguments after `--`.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$ROOT/scripts/crash_report.sh"
# shellcheck source=privacy_consent.sh
source "$ROOT/scripts/privacy_consent.sh"
GODOT_BIN="${GODOT:-godot}"
OUT_ROOT="${TOWNSMITH_CRASH_DIR:-$ROOT/crash_reports}"
SETTINGS_FILE="${TOWNSMITH_SETTINGS:-}"
SELF_TEST=0
JSON=0
JSON_HINT=0
JSON_EMITTED=0
JSON_RUNNING=0
OUT_SET=0
SETTINGS_SET=0
GODOT_ARGS=()

usage() {
	awk 'NR > 1 && /^set -euo pipefail$/ { exit } NR > 1 { sub(/^# ?/, ""); print }' \
		"${BASH_SOURCE[0]}"
}

# Collapse a diagnostic into one line and bound it.
bounded_text() {
	local text="$1" max="${2:-240}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	if (( ${#text} > max )); then
		text="${text:0:max-3}..."
	fi
	printf '%s' "$text"
}

# Rewrite machine-specific roots to `.` and hide remaining absolute paths so a
# JSON diagnostic is bounded and carries no checkout, temp, or home path.
sanitize_text() {
	local text="$1" max="${2:-240}" root
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	for root in "$ROOT" "$OUT_ROOT" "${TMPDIR:-/tmp}" "${HOME:-}"; do
		# Only absolute roots: a short relative --out value must not rewrite
		# ordinary words in the diagnostic.
		[[ "$root" == /* && "$root" != "/" ]] || continue
		text="${text//"$root"/.}"
	done
	text="$(sed -E 's#(^|[[:space:]"=(])/[^[:space:]"]*#\1<path>#g' <<<"$text")"
	bounded_text "$text" "$max"
}

# One bounded error object with a stable key order.
emit_error_json() {
	local code="$1" message="$2"
	JSON_CODE="$code" JSON_MESSAGE="$message" python3 - <<'PY'
import json
import os

print(json.dumps(
    {
        "status": "error",
        "code": os.environ["JSON_CODE"],
        "message": os.environ["JSON_MESSAGE"],
    },
    separators=(",", ":"),
    ensure_ascii=True,
))
PY
	JSON_EMITTED=1
}

# Strict CLI failure: one bounded stderr line, plus the JSON error object when
# an exact --json was requested. Always exits 2.
cli_error() {
	local message
	message="$(sanitize_text "$1" 240)"
	printf 'crash_report: %s\n' "$message" >&2
	if (( JSON_HINT )); then
		emit_error_json invalid_arguments "$message"
	fi
	exit 2
}

# --- JSON result ------------------------------------------------------------
# Entries are collected in sorted path order; the manifest hash covers the
# sorted `path<TAB>sha256` lines, so equal file sets at equal paths hash
# equally.
JSON_FILE_PATHS=()
JSON_FILE_BYTES=()
JSON_FILE_SHA=()
JSON_FILE_COUNT=0
JSON_FILE_TOTAL=0
JSON_MANIFEST_LINES=""

json_reset_files() {
	JSON_FILE_PATHS=()
	JSON_FILE_BYTES=()
	JSON_FILE_SHA=()
	JSON_FILE_COUNT=0
	JSON_FILE_TOTAL=0
	JSON_MANIFEST_LINES=""
}

json_add_file() { # relative path, actual path
	local rel="$1" file="$2" size sha
	size="$(wc -c < "$file" | tr -d ' ')"
	sha="$(sha256sum "$file" | cut -d' ' -f1)"
	JSON_FILE_PATHS[$JSON_FILE_COUNT]="$rel"
	JSON_FILE_BYTES[$JSON_FILE_COUNT]="$size"
	JSON_FILE_SHA[$JSON_FILE_COUNT]="$sha"
	JSON_FILE_COUNT=$((JSON_FILE_COUNT + 1))
	JSON_FILE_TOTAL=$((JSON_FILE_TOTAL + size))
	JSON_MANIFEST_LINES+="$rel"$'\t'"$sha"$'\n'
}

json_manifest_sha() {
	if [[ "$JSON_FILE_COUNT" -eq 0 ]]; then
		printf 'null\n'
		return 0
	fi
	printf '"%s"\n' \
		"$(printf '%s' "$JSON_MANIFEST_LINES" | LC_ALL=C sort | sha256sum | cut -d' ' -f1)"
}

emit_result_json() { # status crash_id crash_count exit signal reason
	local status="$1" crash_id="$2" crash_count="$3" code="$4" sig="$5" reason="$6"
	local idx id_json=null reason_json=null
	[[ "$crash_id" == "-" ]] || id_json="\"$crash_id\""
	[[ "$reason" == "-" ]] || reason_json="\"$reason\""
	printf '{"status":"%s","crash_id":%s,"crash_count":%s,"exit":%s,"signal":"%s","reason":%s,"files":[' \
		"$status" "$id_json" "$crash_count" "$code" "$sig" "$reason_json"
	for (( idx = 0; idx < JSON_FILE_COUNT; idx++ )); do
		(( idx == 0 )) || printf ','
		printf '{"path":"%s","bytes":%s,"sha256":"%s"}' \
			"${JSON_FILE_PATHS[$idx]}" "${JSON_FILE_BYTES[$idx]}" "${JSON_FILE_SHA[$idx]}"
	done
	printf '],"bytes":%s,"manifest_sha256":%s}\n' "$JSON_FILE_TOTAL" "$(json_manifest_sha)"
	JSON_EMITTED=1
}

# Unexpected `set -e` failure while --json is active: still emit one object.
# The wrapped child runs under `set +e`, so its non-zero exit is expected and
# must not be reported as an internal failure.
json_on_error() {
	local rc=$?
	if (( JSON_RUNNING )); then
		return 0
	fi
	trap - ERR
	if (( JSON && ! JSON_EMITTED )); then
		emit_error_json internal_error "unexpected failure (exit $rc)"
	fi
	exit "$rc"
}

# An exact --json before `--` means usage errors also get the JSON object.
for arg in "$@"; do
	[[ "$arg" == "--" ]] && break
	case "$arg" in
		--json | --json=*) JSON_HINT=1 ;;
	esac
done

while [[ $# -gt 0 ]]; do
	case "$1" in
		--json)
			(( JSON == 0 )) || cli_error "duplicate argument: --json"
			JSON=1
			shift
			;;
		--json=*)
			cli_error "invalid argument: --json does not take a value"
			;;
		--self-test)
			(( SELF_TEST == 0 )) || cli_error "duplicate argument: --self-test"
			SELF_TEST=1
			shift
			;;
		--out)
			(( OUT_SET == 0 )) || cli_error "duplicate argument: --out"
			[[ $# -ge 2 && "$2" != --* ]] || cli_error "--out needs a directory"
			OUT_ROOT="$2"
			OUT_SET=1
			shift 2
			;;
		--out=*)
			(( OUT_SET == 0 )) || cli_error "duplicate argument: --out"
			OUT_ROOT="${1#--out=}"
			[[ -n "$OUT_ROOT" ]] || cli_error "--out needs a directory"
			OUT_SET=1
			shift
			;;
		--settings)
			(( SETTINGS_SET == 0 )) || cli_error "duplicate argument: --settings"
			[[ $# -ge 2 && "$2" != --* ]] || cli_error "--settings needs a path"
			SETTINGS_FILE="$2"
			SETTINGS_SET=1
			shift 2
			;;
		--settings=*)
			(( SETTINGS_SET == 0 )) || cli_error "duplicate argument: --settings"
			SETTINGS_FILE="${1#--settings=}"
			[[ -n "$SETTINGS_FILE" ]] || cli_error "--settings needs a path"
			SETTINGS_SET=1
			shift
			;;
		--help|-h)
			usage
			exit 0
			;;
		--)
			shift
			GODOT_ARGS+=("$@")
			break
			;;
		*)
			if (( JSON_HINT )); then
				cli_error "unexpected argument: $1"
			fi
			GODOT_ARGS+=("$1")
			shift
			;;
	esac
done

if (( SELF_TEST && JSON )); then
	cli_error "invalid combination: --self-test and --json"
fi
if (( SELF_TEST )) && [[ ${#GODOT_ARGS[@]} -gt 0 ]]; then
	cli_error "invalid combination: --self-test and Godot arguments"
fi
if (( JSON )); then
	trap json_on_error ERR
fi

utc_stamp() {
	date -u +%Y%m%dT%H%M%S%3NZ
}

# Bash reports a signal death as 128+N. Name it for the report; anything else
# is a normal exit status.
signal_name() {
	local status="$1" name
	if (( status > 128 && status < 160 )); then
		name="$(kill -l $((status - 128)) 2>/dev/null || true)"
		name="${name#SIG}"
		printf '%s\n' "${name:-UNKNOWN}"
	else
		printf 'none\n'
	fi
}

user_dir() {
	printf '%s\n' "${TOWNSMITH_USER_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/godot/app_userdata/Townsmith Phase 0}"
}

# `--settings` wins, then `TOWNSMITH_SETTINGS`, then the Godot user directory.
settings_path() {
	printf '%s\n' "${SETTINGS_FILE:-$(user_dir)/settings.cfg}"
}

# Shared environment block: same fields as scripts/collect_logs.sh plus the
# crash-specific result. Duplicated here because that script is unchanged.
write_environment() {
	local out="$1" status="$2" sig="$3"
	{
		echo "collected_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
		echo "report_kind=crash"
		echo "exit_code=$status"
		echo "exit_signal=$sig"
		echo "host=$(uname -srm)"
		echo "cwd=$ROOT"
		echo "git_commit=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
		echo "git_branch=$(git -C "$ROOT" branch --show-current 2>/dev/null || echo unknown)"
		echo "git_dirty=$BUILD_DIRTY"
		echo "godot=${GODOT_BIN}"
		echo "godot_version=${GODOT_VERSION}"
		echo "command=${CHILD_DISPLAY}"
		echo "user_dir=$(user_dir)"
		echo "settings=$(settings_path)"
		echo "crash_reports=${CRASH_MODE}"
		echo "save_dir=$(user_dir)/world_placement"
	} > "$out"
}

# One line per argument, safely quoted for the report.
describe_command() {
	local arg out=""
	for arg in "$@"; do
		printf -v arg '%q' "$arg"
		out+="${out:+ }$arg"
	done
	printf '%s\n' "$out"
}

write_report() {
	local report="$1" status="$2" sig="$3" log="$4"
	{
		echo "# Townsmith incident report"
		echo
		echo "> [!warning] Local only. This directory was written by"
		echo "> \`scripts/crash_report.sh\` and is not uploaded anywhere."
		echo "> Review \`godot.log\` and \`environment.txt\` before sharing."
		echo
		echo "| Field | Value |"
		echo "|---|---|"
		echo "| Captured (UTC) | $(date -u +%Y-%m-%dT%H:%M:%SZ) |"
		echo "| Exit code | \`$status\` |"
		echo "| Signal | \`$sig\` |"
		echo "| Build commit | \`$BUILD_COMMIT\` |"
		echo "| Branch | \`$BUILD_BRANCH\` |"
		echo "| Worktree dirty | \`$BUILD_DIRTY\` |"
		echo "| Godot | \`$GODOT_BIN\` (\`$GODOT_VERSION\`) |"
		echo "| Host | \`$(uname -srm)\` |"
		echo "| Crash consent | \`$CRASH_MODE\` |"
		echo
		echo "## Command"
		echo
		echo '```text'
		echo "godot --path godot $CHILD_DISPLAY"
		echo '```'
		echo
		echo "## Files"
		echo
		echo "- \`godot.log\` — full stdout/stderr of the run (teed live)."
		echo "- \`environment.txt\` — collected_at, exit code/signal, git, Godot, user paths."
		echo
		echo "## Consent"
		echo
		echo "The settings file recorded \`[privacy] crash_reports=$CRASH_MODE\`."
		echo "Local crash reports only. Off: none. Ask: after a crash. Always:"
		echo "automatic. No upload. This wrapper has no network or upload path;"
		echo "review the log and environment before sharing them."
		echo
		echo "## Next steps"
		echo
		echo "1. Read the log tail below; correlate with the last action before the exit."
		echo "2. Attach this directory (or its three files) to the bug report."
		echo "3. For settings and save-slot checksums, run"
		echo "   \`./scripts/collect_logs.sh --log <this-dir>/godot.log\`."
		echo "4. Save JSON is never copied unless you pass \`--include-saves\`"
		echo "   to \`collect_logs.sh\`; the wrapper itself copies no player data."
		echo "5. Nothing is sent over the network and no crash is uploaded."
		echo
		echo "## Log tail (last 40 lines)"
		echo
		echo '```text'
		tail -n 40 "$log" || true
		echo '```'
	} > "$report"
}

# --- JSON self-test ---------------------------------------------------------
# Deterministic cases: clean, captured, signal, consent-off, Godot-argument
# pass-through after `--`, repeated-run manifest determinism, and strict
# argument rejection.
json_self_test() {
	local tmp="$1" failures=0 cases=0 status
	local json_out="$tmp/json_out"
	local -a JSON_ENV=()
	mkdir -p "$json_out"

	json_fail() {
		echo "CRASH_REPORT_JSON_SELFTEST case=$CASE status=failed check=$1" >&2
		failures=$((failures + 1))
	}

	# One LF-terminated object in the documented key order, path-free, with a
	# consistent file list and manifest hash.
	check_success_json() { # file status exit files crash_count reason id
		JSON_FILE="$1" JSON_EXPECT_STATUS="$2" JSON_EXPECT_EXIT="$3" \
			JSON_EXPECT_FILES="$4" JSON_EXPECT_CRASHES="$5" \
			JSON_EXPECT_REASON="$6" JSON_EXPECT_ID="$7" JSON_FORBIDDEN="$tmp" \
			python3 - <<'PY'
import hashlib
import json
import os
import re

raw = open(os.environ["JSON_FILE"], "rb").read()
if not raw.endswith(b"\n") or b"\n" in raw[:-1]:
    raise SystemExit("not one LF-terminated line")
doc = json.loads(raw)
order = ["status", "crash_id", "crash_count", "exit", "signal", "reason",
         "files", "bytes", "manifest_sha256"]
if list(doc) != order:
    raise SystemExit("unexpected key order")
if doc["status"] != os.environ["JSON_EXPECT_STATUS"]:
    raise SystemExit("unexpected status")
if doc["exit"] != int(os.environ["JSON_EXPECT_EXIT"]):
    raise SystemExit("unexpected exit")
if doc["crash_count"] != int(os.environ["JSON_EXPECT_CRASHES"]):
    raise SystemExit("unexpected crash count")
if len(doc["files"]) != int(os.environ["JSON_EXPECT_FILES"]):
    raise SystemExit("unexpected file count")
reason = os.environ["JSON_EXPECT_REASON"]
if doc["reason"] != (None if reason == "null" else reason):
    raise SystemExit("unexpected reason")
if os.environ["JSON_EXPECT_ID"] == "null":
    if doc["crash_id"] is not None:
        raise SystemExit("unexpected crash id")
elif not re.fullmatch(r"crash_[0-9]{8}T[0-9]{6}[0-9]{3}Z(_[0-9]+)?", doc["crash_id"] or ""):
    raise SystemExit("bad crash id")

forbidden = os.environ["JSON_FORBIDDEN"]

def walk(value):
    if isinstance(value, str):
        if value.startswith("/") or forbidden in value:
            raise SystemExit("absolute path leaked")
    elif isinstance(value, dict):
        for key, item in value.items():
            if key in ("captured_at", "collected_at", "timestamp"):
                raise SystemExit("timestamp field")
            walk(item)
    elif isinstance(value, list):
        for item in value:
            walk(item)

walk(doc)
lines = []
total = 0
paths = []
for entry in doc["files"]:
    if list(entry) != ["path", "bytes", "sha256"]:
        raise SystemExit("unexpected file entry keys")
    if entry["path"].startswith("/") or not re.fullmatch(r"[0-9a-f]{64}", entry["sha256"]):
        raise SystemExit("bad file entry")
    paths.append(entry["path"])
    total += entry["bytes"]
    lines.append(entry["path"] + "\t" + entry["sha256"] + "\n")
if paths != sorted(paths):
    raise SystemExit("files not sorted")
if total != doc["bytes"]:
    raise SystemExit("byte total mismatch")
if lines:
    expected = hashlib.sha256("".join(sorted(lines)).encode()).hexdigest()
    if doc["manifest_sha256"] != expected:
        raise SystemExit("manifest mismatch")
elif doc["manifest_sha256"] is not None:
    raise SystemExit("manifest should be null")
PY
	}

	json_success_case() { # label child expected_status expected_exit args...
		local label="$1" child="$2" expected_status="$3" expected_exit="$4"
		shift 4
		local file="$tmp/json_$label.out" errfile="$tmp/json_$label.err"
		local files crashes reason id
		case "$expected_status" in
			clean) files=1 crashes=0 reason=null id=null ;;
			captured) files=3 crashes=1 reason=null id=crash ;;
			skipped) files=0 crashes=0 reason=off id=null ;;
			*) files=0 crashes=0 reason=null id=null ;;
		esac
		CASE="$label"
		status=0
		set +e
		env CRASH_REPORT_TEST_CHILD="$child" ${JSON_ENV[@]+"${JSON_ENV[@]}"} \
			"$SELF" --json --out "$json_out" "$@" >"$file" 2>"$errfile"
		status=$?
		set -e
		[[ "$status" -eq "$expected_exit" ]] || json_fail "exit=$status want=$expected_exit"
		check_success_json "$file" "$expected_status" "$expected_exit" \
			"$files" "$crashes" "$reason" "$id" || json_fail "schema"
		grep -q "$CHILD_MARKER" "$errfile" || json_fail "stderr-marker"
		cases=$((cases + 1))
	}

	EXPECTED_SIGNAL=none CHILD_MARKER='json-clean-marker'
	json_success_case clean 'printf "json-clean-marker\n"; exit 0' clean 0
	EXPECTED_SIGNAL=none CHILD_MARKER='json-fail-marker'
	json_success_case captured 'printf "json-fail-marker\n"; printf "simulated failure\n" >&2; exit 7' captured 7
	EXPECTED_SIGNAL=TERM CHILD_MARKER='json-signal-marker'
	json_success_case signal 'printf "json-signal-marker\n"; kill -TERM $$' captured 143

	# Consent off: no files, reason off, child still runs, marker on stderr.
	local off_settings="$tmp/json_off.cfg"
	printf '[settings]\nversion=1\n\n[privacy]\ncrash_reports="off"\n' > "$off_settings"
	JSON_ENV=(TOWNSMITH_SETTINGS="$off_settings")
	EXPECTED_SIGNAL=none CHILD_MARKER='json-off-marker'
	json_success_case consent_off 'printf "json-off-marker\n"; exit 9' skipped 9
	JSON_ENV=()

	# Godot arguments after `--` are passed through, not parsed as wrapper flags.
	EXPECTED_SIGNAL=none CHILD_MARKER='json-passthrough-marker'
	json_success_case passthrough 'printf "json-passthrough-marker\n"; exit 0' clean 0 -- --playtest

	# Same child and content: the byte total and per-file hash repeat even
	# though the timestamped log path differs.
	local first second
	first="$(CRASH_REPORT_TEST_CHILD='printf "json-repeat-marker\n"; exit 0' "$SELF" --json --out "$json_out" 2>/dev/null)"
	second="$(CRASH_REPORT_TEST_CHILD='printf "json-repeat-marker\n"; exit 0' "$SELF" --json --out "$json_out" 2>/dev/null)"
	CASE=determinism
	if [[ "$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(d["bytes"], d["files"][0]["sha256"])' "$first")" != \
		"$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(d["bytes"], d["files"][0]["sha256"])' "$second")" ]]; then
		json_fail "output-changed"
	fi
	cases=$((cases + 1))

	# Strict arguments: exit 2, bounded stderr, and the JSON error object only
	# when an exact --json was on the command line.
	json_arg_case() { # label expected_exit want_json args...
		local label="$1" expected="$2" want="$3"
		shift 3
		local file="$tmp/json_arg_$label.out" errfile="$tmp/json_arg_$label.err"
		CASE="arg_$label"
		status=0
		set +e
		"$SELF" "$@" >"$file" 2>"$errfile"
		status=$?
		set -e
		[[ "$status" -eq "$expected" ]] || json_fail "exit=$status want=$expected"
		[[ -s "$errfile" ]] || json_fail "stderr-empty"
		[[ "$(wc -c < "$errfile" | tr -d ' ')" -le 1024 ]] || json_fail "stderr-not-bounded"
		if [[ "$want" == json ]]; then
			JSON_FILE="$file" python3 - <<'PY' || json_fail "error-object"
import json
import os

raw = open(os.environ["JSON_FILE"], "rb").read()
if not raw.endswith(b"\n") or b"\n" in raw[:-1]:
    raise SystemExit("not one line")
doc = json.loads(raw)
if list(doc) != ["status", "code", "message"]:
    raise SystemExit("unexpected key order")
if doc["status"] != "error" or doc["code"] != "invalid_arguments":
    raise SystemExit("unexpected error object")
if not doc["message"] or len(doc["message"]) > 240:
    raise SystemExit("message not bounded")
PY
		else
			[[ ! -s "$file" ]] || json_fail "unexpected-stdout"
		fi
		cases=$((cases + 1))
	}

	json_arg_case duplicate_json 2 json --json --json
	json_arg_case json_value 2 json --json=yes
	json_arg_case unknown_flag 2 json --json --bogus
	json_arg_case stray_positional 2 json --json stray
	json_arg_case duplicate_out 2 json --json --out a --out b
	json_arg_case missing_out 2 json --json --out
	json_arg_case self_test_json 2 json --self-test --json
	json_arg_case self_test_args 2 none --self-test -- --playtest
	json_arg_case text_duplicate_out 2 none --out a --out b

	if (( failures != 0 )); then
		echo "CRASH_REPORT_JSON_SELFTEST status=failed failures=$failures" >&2
		return 1
	fi
	echo "CRASH_REPORT_JSON_SELFTEST cases=$cases status=ok"
}

# --- self-test -------------------------------------------------------------
# Runs the wrapper twice against simulated children (fail, clean) and once
# against a self-signalling child, then asserts the files and markers. The JSON
# phase then covers the machine-readable contract and strict arguments.
self_test() {
	local tmp failures=0
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-crash-report.XXXXXX")"
	trap "rm -rf '$tmp'" EXIT
	mkdir -p "$tmp/out"

	fail() {
		echo "CRASH_REPORT_SELFTEST case=$CASE status=failed check=$1" >&2
		failures=$((failures + 1))
	}

	run_case() {
		local label="$1" child="$2" expected_status="$3" expected_kind="$4"
		local out="$tmp/$label.out" status=0 marker path before after
		local expected_code="$expected_status"
		CASE="$label"
		before="$(find "$tmp/out" -mindepth 1 -maxdepth 1 -type d -name 'crash_*' | wc -l)"

		set +e
		CRASH_REPORT_TEST_CHILD="$child" "$SELF" --out "$tmp/out" >"$out" 2>&1
		status=$?
		set -e
		cat "$out"

		[[ $status -eq $expected_status ]] || fail "exit=$status want=$expected_status"

		if [[ "$expected_kind" == "captured" ]]; then
			marker="$(grep -E '^CRASH_REPORT status=captured ' "$out" | tail -1 || true)"
			[[ -n "$marker" ]] || { fail "marker-captured"; return; }
			path="${marker#CRASH_REPORT status=captured path=}"
			[[ "$path" == *" exit="* ]] || { fail "marker-shape"; return; }
			local marker_exit="${path##*exit=}"
			path="${path% exit=*}"
			[[ "$marker_exit" == "$expected_code" ]] || fail "marker-exit=$marker_exit"
			[[ -d "$path" ]] || { fail "report-dir"; return; }
			[[ "$(basename "$path")" =~ ^crash_[0-9]{8}T[0-9]{6}[0-9]{3}Z(_[0-9]+)?$ ]] ||
				fail "report-name=$(basename "$path")"
			local f
			for f in report.md godot.log environment.txt; do
				[[ -s "$path/$f" ]] || fail "missing-$f"
			done
			[[ -s "$path/report.md" ]] && {
				grep -q "^| Exit code | \`$expected_code\` |$" "$path/report.md" || fail "report-exit"
				grep -q "^| Signal | \`$EXPECTED_SIGNAL\` |$" "$path/report.md" || fail "report-signal"
				grep -q '^> \[!warning\] Local only\.' "$path/report.md" || fail "report-local-only"
			}
			[[ -s "$path/environment.txt" ]] && {
				grep -q "^exit_code=$expected_code$" "$path/environment.txt" || fail "env-exit"
				grep -q "^exit_signal=$EXPECTED_SIGNAL$" "$path/environment.txt" || fail "env-signal"
				grep -q '^git_commit=' "$path/environment.txt" || fail "env-commit"
				grep -q '^godot_version=' "$path/environment.txt" || fail "env-godot"
			}
			[[ -s "$path/godot.log" ]] && {
				grep -q "$CHILD_MARKER" "$path/godot.log" || fail "log-tee"
			}
		else
			marker="$(grep -E '^CRASH_REPORT status=clean ' "$out" | tail -1 || true)"
			[[ -n "$marker" ]] || { fail "marker-clean"; return; }
			path="${marker#CRASH_REPORT status=clean path=}"
			[[ -f "$path" ]] || { fail "clean-log"; return; }
			[[ -s "$path" ]] || fail "clean-log-empty"
			grep -q "$CHILD_MARKER" "$path" || fail "clean-log-tee"
			after="$(find "$tmp/out" -mindepth 1 -maxdepth 1 -type d -name 'crash_*' | wc -l)"
			[[ "$before" == "$after" ]] || fail "clean-created-report"
		fi
	}

	EXPECTED_SIGNAL=none CHILD_MARKER='child-fail-marker'
	run_case fail 'printf "child-fail-marker\n"; printf "simulated failure\n" >&2; exit 7' 7 captured
	EXPECTED_SIGNAL=TERM CHILD_MARKER='child-signal-marker'
	run_case signal 'printf "child-signal-marker\n"; kill -TERM $$' 143 captured
	EXPECTED_SIGNAL=none CHILD_MARKER='child-clean-marker'
	run_case clean 'printf "child-clean-marker\n"; exit 0' 0 clean

	# The clean case must not have written a crash report, and the two captured
	# cases must be distinct directories.
	[[ "$(find "$tmp/out" -mindepth 1 -maxdepth 1 -type d -name 'crash_*' | wc -l)" -eq 2 ]] ||
		fail "report-count"

	# `[privacy] crash_reports=off` still runs the child but writes nothing.
	CASE=consent_off
	local off_settings="$tmp/off.cfg" off_out="$tmp/off.out" off_status=0
	printf '[settings]\nversion=1\n\n[privacy]\ncrash_reports="off"\n' > "$off_settings"
	set +e
	TOWNSMITH_SETTINGS="$off_settings" CRASH_REPORT_TEST_CHILD='printf "off-child-marker\n"; exit 9' \
		"$SELF" --out "$tmp/out" >"$off_out" 2>&1
	off_status=$?
	set -e
	cat "$off_out"
	[[ $off_status -eq 9 ]] || fail "consent-off-exit=$off_status"
	grep -qx 'CRASH_CONSENT skipped=1 reason=off' "$off_out" || fail "consent-off-marker"
	[[ "$(find "$tmp/out" -mindepth 1 -maxdepth 1 -type d -name 'crash_*' | wc -l)" -eq 2 ]] ||
		fail "consent-off-report"
	[[ "$(find "$tmp/out" -mindepth 1 -maxdepth 1 -type f -name 'godot_*' | wc -l)" -eq 0 ]] ||
		fail "consent-off-log"

	if ! json_self_test "$tmp"; then
		failures=$((failures + 1))
	fi

	if [[ $failures -ne 0 ]]; then
		echo "CRASH_REPORT_SELFTEST status=failed failures=$failures" >&2
		exit 1
	fi
	echo "CRASH_REPORT_SELFTEST status=ok cases=4 captured=2 clean=1 signal=1 consent=1"
}

if [[ $SELF_TEST -eq 1 ]]; then
	self_test
	exit 0
fi

# --- build identity and toolchain (captured before the run) -----------------
BUILD_COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
BUILD_BRANCH="$(git -C "$ROOT" branch --show-current 2>/dev/null || echo unknown)"
if [[ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null || true)" ]]; then
	BUILD_DIRTY=yes
else
	BUILD_DIRTY=no
fi
GODOT_VERSION="not-found"
if command -v "$GODOT_BIN" >/dev/null 2>&1; then
	GODOT_VERSION="$("$GODOT_BIN" --version 2>/dev/null | head -1 || true)"
	[[ -n "$GODOT_VERSION" ]] || GODOT_VERSION=unknown
fi

# Test-only hook: scripts/smoke_crash_report.sh drives the wrapper through
# --self-test, which sets this so no Godot install is required.
if [[ -n "${CRASH_REPORT_TEST_CHILD:-}" ]]; then
	CHILD_DISPLAY="<simulated: $CRASH_REPORT_TEST_CHILD>"
else
	CHILD_DISPLAY="$(describe_command ${GODOT_ARGS[@]+"${GODOT_ARGS[@]}"})"
	if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
		if (( JSON )); then
			emit_error_json godot_missing \
				"$(sanitize_text "Godot binary not found: $GODOT_BIN (set GODOT)")"
		fi
		echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
		exit 127
	fi
fi

# The menu and this wrapper share `[privacy] crash_reports`; `off` must not
# create the log directory or a report, but the wrapped process still runs.
CRASH_MODE="$(privacy_mode_from_settings "$(settings_path)")"
if ! privacy_capture_enabled "$CRASH_MODE"; then
	if (( JSON )); then
		echo "CRASH_CONSENT skipped=1 reason=off" >&2
	else
		echo "CRASH_CONSENT skipped=1 reason=off"
	fi
	set +e
	JSON_RUNNING=1
	if [[ -n "${CRASH_REPORT_TEST_CHILD:-}" ]]; then
		if (( JSON )); then
			bash -c "$CRASH_REPORT_TEST_CHILD" >&2 2>&1
		else
			bash -c "$CRASH_REPORT_TEST_CHILD"
		fi
		STATUS=$?
	else
		if (( JSON )); then
			"$GODOT_BIN" --path "$ROOT/godot" ${GODOT_ARGS[@]+"${GODOT_ARGS[@]}"} >&2 2>&1
		else
			"$GODOT_BIN" --path "$ROOT/godot" ${GODOT_ARGS[@]+"${GODOT_ARGS[@]}"}
		fi
		STATUS=$?
	fi
	JSON_RUNNING=0
	set -e
	if (( JSON )); then
		json_reset_files
		emit_result_json skipped - 0 "$STATUS" "$(signal_name "$STATUS")" off
	fi
	exit "$STATUS"
fi

mkdir -p "$OUT_ROOT/logs"
OUT_ROOT="$(cd "$OUT_ROOT" && pwd)"
STAMP="$(utc_stamp)"
RUN_LOG="$OUT_ROOT/logs/godot_$STAMP.log"
[[ -e "$RUN_LOG" ]] && RUN_LOG="$OUT_ROOT/logs/godot_${STAMP}_$$.log"
REPORT="$OUT_ROOT/crash_$STAMP"
[[ -e "$REPORT" ]] && REPORT="$OUT_ROOT/crash_${STAMP}_$$"

echo "CRASH_REPORT_RUN status=started log=$RUN_LOG commit=$BUILD_COMMIT" >&2

set +e
JSON_RUNNING=1
if [[ -n "${CRASH_REPORT_TEST_CHILD:-}" ]]; then
	if (( JSON )); then
		bash -c "$CRASH_REPORT_TEST_CHILD" 2>&1 | tee "$RUN_LOG" >&2
	else
		bash -c "$CRASH_REPORT_TEST_CHILD" 2>&1 | tee "$RUN_LOG"
	fi
	STATUS=${PIPESTATUS[0]}
else
	if (( JSON )); then
		"$GODOT_BIN" --path "$ROOT/godot" ${GODOT_ARGS[@]+"${GODOT_ARGS[@]}"} 2>&1 | tee "$RUN_LOG" >&2
	else
		"$GODOT_BIN" --path "$ROOT/godot" ${GODOT_ARGS[@]+"${GODOT_ARGS[@]}"} 2>&1 | tee "$RUN_LOG"
	fi
	STATUS=${PIPESTATUS[0]}
fi
JSON_RUNNING=0
set -e

SIGNAL="$(signal_name "$STATUS")"

if [[ $STATUS -eq 0 ]]; then
	if (( JSON )); then
		json_reset_files
		json_add_file "${RUN_LOG#"$OUT_ROOT"/}" "$RUN_LOG"
		emit_result_json clean - 0 0 none -
	else
		echo "CRASH_REPORT status=clean path=$RUN_LOG"
	fi
	exit 0
fi

mkdir -p "$REPORT"
mv "$RUN_LOG" "$REPORT/godot.log"
LOG="$REPORT/godot.log"
write_environment "$REPORT/environment.txt" "$STATUS" "$SIGNAL"
write_report "$REPORT/report.md" "$STATUS" "$SIGNAL" "$LOG"

if (( JSON )); then
	json_reset_files
	for f in environment.txt godot.log report.md; do
		json_add_file "${REPORT#"$OUT_ROOT"/}/$f" "$REPORT/$f"
	done
fi

# `ask` shows the consent copy on the first captured crash. The same copy is
# in Settings; the menu reads the setting, this file is the local record.
if [[ "$CRASH_MODE" == "ask" && ! -e "$OUT_ROOT/CONSENT.txt" ]]; then
	{
		echo "Townsmith crash reports are local only."
		echo "Off: none. Ask: after a crash. Always: automatic. No upload."
		echo "This build has no telemetry or network upload path."
		echo "Delete crash_reports/ and log_bundles/ to remove local evidence."
	} > "$OUT_ROOT/CONSENT.txt"
	if (( JSON )); then
		echo "CRASH_CONSENT mode=ask notice=first" >&2
	else
		echo "CRASH_CONSENT mode=ask notice=first"
	fi
fi

if (( JSON )); then
	emit_result_json captured "$(basename "$REPORT")" 1 "$STATUS" "$SIGNAL" -
else
	echo "CRASH_REPORT status=captured path=$REPORT exit=$STATUS"
fi
exit "$STATUS"
