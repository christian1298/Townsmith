#!/usr/bin/env bash
# Deterministic long-session soak (docs/15, docs/101).
#
# Usage:
#   ./scripts/soak_session.sh [--days N] [--runs N] [--smoke] [--json]
#
# The default run advances 30 game days, saves/reloads every 5 days, and
# writes a JSON report under benchmarks/results/soak/. It exits nonzero on
# checksum drift, a failed save, or leftover .tmp files.
#
# --json prints exactly one compact JSON object on stdout and nothing else:
#   {"status":"ok","session":"soak","mode":"smoke","runs":1,"days":1,"ticks":288,
#    "checkpoints":1,"drift":0,"save_failures":0,"stalled":0,"deterministic":true}
# It carries no timestamp or absolute path, so repeated runs are byte-identical.
# On failure --json prints one bounded error object on stdout and a bounded
# diagnostic on stderr; the exit status stays nonzero.
#
# Strict CLI: --days and --runs take exactly one value, --smoke and --json may
# appear once, and --json=VALUE, unknown flags, and stray positionals are
# rejected with exit 2.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DAYS=30
DAYS_SET=0
RUNS=1
RUNS_SET=0
SMOKE=0
SMOKE_SET=0
JSON=0
JSON_SET=0

# Hint for argument errors: --json was requested somewhere on the command
# line, so a strict-CLI failure still emits the machine-readable error object.
JSON_HINT=0
for arg in "$@"; do
	case "$arg" in
		--json|--json=*) JSON_HINT=1 ;;
	esac
done

# Bounded single-line text for stderr diagnostics.
bound_text() {
	local text="$1" limit="${2:-512}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	if (( ${#text} > limit )); then
		text="${text:0:limit-3}..."
	fi
	printf '%s' "$text"
}

# One compact, bounded error object (no paths, no timestamps).
emit_error_json() {
	local code="$1" message="$2"
	JSON_CODE="$code" JSON_MESSAGE="$message" python3 - <<'PY'
import json
import os

message = " ".join(os.environ["JSON_MESSAGE"].split())
if len(message) > 512:
    message = message[:509] + "..."
print(json.dumps(
    {"status": "error", "code": os.environ["JSON_CODE"], "message": message},
    separators=(",", ":"),
))
PY
}

cli_error() {
	local message="$1"
	printf '%s\n' "$(bound_text "$message")" >&2
	if (( JSON_HINT )); then
		emit_error_json "invalid_arguments" "$message"
	fi
	exit 2
}

# Summarize the report the soak binary wrote. Field order is the contract.
emit_ok_json() {
	local report="$1"
	JSON_REPORT="$report" python3 - <<'PY'
import json
import os

try:
    with open(os.environ["JSON_REPORT"], encoding="utf-8") as handle:
        doc = json.load(handle)
except (OSError, ValueError):
    raise SystemExit("soak report could not be read")
run = doc.get("run") or {}
payload = {
    "status": "ok",
    "session": "soak",
    "mode": doc.get("mode"),
    "runs": doc.get("runs"),
    "days": run.get("days"),
    "ticks": run.get("ticks"),
    "checkpoints": run.get("checkpoints"),
    "drift": run.get("drift"),
    "save_failures": run.get("save_failures"),
    "stalled": run.get("stalled"),
    "deterministic": doc.get("deterministic"),
}
print(json.dumps(payload, separators=(",", ":")))
PY
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--days)
			(( DAYS_SET == 0 )) || cli_error "duplicate argument: --days"
			[[ $# -ge 2 && "$2" != --* ]] || cli_error "missing value for --days"
			DAYS="$2"; DAYS_SET=1; shift 2
			;;
		--runs)
			(( RUNS_SET == 0 )) || cli_error "duplicate argument: --runs"
			[[ $# -ge 2 && "$2" != --* ]] || cli_error "missing value for --runs"
			RUNS="$2"; RUNS_SET=1; shift 2
			;;
		--smoke)
			(( SMOKE_SET == 0 )) || cli_error "duplicate argument: --smoke"
			SMOKE=1; SMOKE_SET=1; shift
			;;
		--json)
			(( JSON_SET == 0 )) || cli_error "duplicate argument: --json"
			JSON=1; JSON_SET=1; shift
			;;
		--json=*)
			cli_error "invalid argument: $1"
			;;
		-h|--help)
			sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*)
			cli_error "unknown argument: $1"
			;;
	esac
done

OUT_DIR="$ROOT/benchmarks/results/soak"
mkdir -p "$OUT_DIR"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
REPORT="$OUT_DIR/soak_${STAMP}.json"

ARGS=(--runs "$RUNS" --report "$REPORT")
# --smoke without --days lets the binary pick its 1-day duration and matching
# checkpoint interval; pinning --days here would keep the 5-day default.
if [[ $DAYS_SET -eq 1 ]]; then
	ARGS=(--days "$DAYS" "${ARGS[@]}")
fi
if [[ $SMOKE -eq 1 ]]; then
	ARGS+=(--smoke)
fi

set +e
OUTPUT="$(TMPDIR="${TMPDIR:-/var/tmp}" cargo run -q --manifest-path "$ROOT/Cargo.toml" \
	-p townsmith-bench --bin soak -- "${ARGS[@]}" 2>&1)"
STATUS=$?
set -e

# A soak failure: JSON mode gets one bounded error object plus bounded stderr,
# text mode keeps the historical marker line.
fail() {
	local message="$1"
	if (( JSON )); then
		emit_error_json "soak_session_failed" "$message"
		printf 'soak_session: %s\n' "$(bound_text "$message")" >&2
		if [[ -n "$OUTPUT" ]]; then
			printf '%s\n' "$OUTPUT" | tail -n 20 | cut -c1-240 >&2 || true
		fi
	else
		echo "Soak failed: $message" >&2
	fi
	exit 1
}

if (( JSON == 0 )); then
	printf '%s\n' "$OUTPUT"
fi

MARKER="$(grep '^SOAK ' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$MARKER" ]]; then
	fail "no marker"
fi
if [[ "$MARKER" != *"drift=0"* || "$MARKER" != *"status=ok"* ]]; then
	fail "$MARKER"
fi
if [[ $STATUS -ne 0 ]]; then
	fail "binary exited with $STATUS"
fi

if (( JSON )); then
	if ! emit_ok_json "$REPORT"; then
		fail "could not summarize report"
	fi
else
	echo "SOAK_SESSION status=ok report=$REPORT"
fi
