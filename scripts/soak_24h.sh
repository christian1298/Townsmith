#!/usr/bin/env bash
# Four-player dedicated-server soak wrapper (docs/87, docs/104).
#
# Usage:
#   ./scripts/soak_24h.sh --smoke          # ~30 s, for CI/local checks
#   ./scripts/soak_24h.sh --hours 24       # real soak, writes a report
#   ./scripts/soak_24h.sh --hours 1 --out /tmp/soak
#   ./scripts/soak_24h.sh --smoke --json   # one compact JSON object on stdout
#
# Starts one authoritative server and four headless clients. Each client runs
# the normal MP smoke (welcome, ping, snapshot, reject, road, interest) and
# exits; the wrapper repeats fresh clients for the duration, samples server RSS,
# restarts a crashed server at most once per hour, and writes a JSON+Markdown
# report. Reports are local; nothing is uploaded.
#
# --json replaces the text markers with exactly one compact JSON object on
# stdout (sorted keys; no timestamps, report paths, or absolute paths):
#   {"clients_failed":0,"clients_ok":8,"final_checksum":"<hex>","hours":0.0084,
#    "peak_rss_mb":123.4,"rounds":2,"server_restarts":0,"status":"ok"}
# The keys mirror soak_report.json; `status` is "failed" when a client failed,
# exactly like the text marker, and the exit status does not change. The
# JSON+Markdown report files are still written. On a runtime failure stdout
# gets one bounded error object and stderr the bounded diagnostic:
#   {"status":"error","code":"<code>","message":"<bounded text>"}
# Argument errors exit 2 (with the same error object when --json, or a
# malformed --json=VALUE, was supplied). Unknown flags, duplicate flags,
# --json=VALUE, and stray positionals are rejected.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
HOURS=24
HOURS_SET=0
SMOKE=0
SMOKE_SET=0
OUT=""
OUT_SET=0
PORT="${SOAK_PORT:-47123}"
JSON=0
JSON_HINT=0
EMITTED=0

# Collapse a diagnostic to one bounded line.
bound_text() {
	local text="$1" limit="${2:-512}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	if (( ${#text} > limit )); then
		text="${text:0:limit-3}..."
	fi
	printf '%s' "$text"
}

json_escape() {
	local value="$1"
	value="${value//\\/\\\\}"
	value="${value//\"/\\\"}"
	value="${value//$'\n'/ }"
	value="${value//$'\r'/ }"
	value="${value//$'\t'/ }"
	printf '%s' "$value"
}

# One bounded, path-free error object. The checkout root is redacted.
emit_error_json() {
	local code="$1" message
	message="$(bound_text "$2")"
	message="${message//"$ROOT/"}"
	message="${message//"$ROOT"/.}"
	printf '{"status":"error","code":"%s","message":"%s"}\n' \
		"$code" "$(json_escape "$message")"
}

# Strict CLI failure: the historical stderr line, plus a JSON object on stdout
# when a --json request (even a malformed one) was recognizable. Always exits 2.
usage_error() {
	local message
	message="$(bound_text "$1")"
	printf '%s\n' "$message" >&2
	if (( JSON_HINT )); then
		emit_error_json "invalid_arguments" "$message"
	fi
	exit 2
}

# An exact --json, or a malformed --json=VALUE, means argument errors also get
# the JSON error object on stdout.
for arg in "$@"; do
	case "$arg" in
		--json | --json=*) JSON_HINT=1 ;;
	esac
done

while [[ $# -gt 0 ]]; do
	case "$1" in
		--smoke)
			(( SMOKE_SET == 0 )) || usage_error "duplicate argument: --smoke"
			SMOKE=1
			SMOKE_SET=1
			shift
			;;
		--hours)
			(( HOURS_SET == 0 )) || usage_error "duplicate argument: --hours"
			[[ $# -ge 2 && "$2" != --* ]] || usage_error "--hours needs a value"
			[[ "$2" =~ ^[0-9]+([.][0-9]+)?$ ]] || usage_error "invalid value for --hours: $2"
			HOURS="$2"
			HOURS_SET=1
			shift 2
			;;
		--out)
			(( OUT_SET == 0 )) || usage_error "duplicate argument: --out"
			[[ $# -ge 2 && "$2" != --* ]] || usage_error "--out needs a path"
			OUT="$2"
			OUT_SET=1
			shift 2
			;;
		--json)
			(( JSON == 0 )) || usage_error "duplicate argument: --json"
			JSON=1
			shift
			;;
		--json=*)
			usage_error "invalid argument: $1"
			;;
		--help|-h)
			sed -n '2,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*)
			usage_error "Unknown argument: $1"
			;;
	esac
done

if [[ $SMOKE -eq 1 ]]; then
	HOURS=0.0084  # ~30 seconds
fi
DURATION_S="$(python3 - "$HOURS" <<'PY'
import sys
print(max(5, int(float(sys.argv[1]) * 3600)))
PY
)"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT="${OUT:-$ROOT/soak_reports/$STAMP}"
mkdir -p "$OUT" || {
	rc=$?
	(( JSON )) && emit_error_json "output_failed" "could not create the output directory"
	exit "$rc"
}
OUT="$(cd "$OUT" && pwd)"
SERVER_LOG="$OUT/server.log"
SERVER_SAVE="$OUT/world.json"
REPORT_JSON="$OUT/soak_report.json"
REPORT_MD="$OUT/soak_report.md"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	(( JSON )) && emit_error_json "godot_missing" "Godot executable not found (set GODOT to the Godot binary)"
	exit 2
fi
if (( JSON )); then
	cargo build --manifest-path "$ROOT/Cargo.toml" -p townsmith-server >/dev/null 2>&1
else
	cargo build --manifest-path "$ROOT/Cargo.toml" -p townsmith-server >/dev/null
fi || {
	rc=$?
	(( JSON )) && emit_error_json "build_failed" "townsmith-server build failed"
	exit "$rc"
}
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SERVER_PID=""
HOLD_S=20
if [[ $SMOKE -eq 0 ]]; then HOLD_S=60; fi
CLIENTS_OK=0
CLIENTS_FAILED=0
ROUNDS=0
RESTARTS=0
LAST_RESTART=0
PEAK_RSS_KB=0
START_EPOCH="$(date +%s)"

cleanup() {
	if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
		kill "$SERVER_PID" 2>/dev/null || true
		wait "$SERVER_PID" 2>/dev/null || true
	fi
}
trap cleanup EXIT

# Unexpected failure: keep the exit status, but still honor the JSON contract.
on_error() {
	local rc=$?
	trap - ERR
	if (( JSON )) && (( EMITTED == 0 )); then
		EMITTED=1
		emit_error_json "soak_failed" "soak failed with exit $rc"
	fi
	exit "$rc"
}
trap on_error ERR

start_server() {
	"$ROOT/target/debug/townsmith-server" --listen "$PORT" --save "$SERVER_SAVE" \
		>>"$SERVER_LOG" 2>&1 &
	SERVER_PID=$!
}

wait_server() {
	for _ in $(seq 1 100); do
		grep -q "SERVER_LISTEN status=ok" "$SERVER_LOG" 2>/dev/null && return 0
		kill -0 "$SERVER_PID" 2>/dev/null || return 1
		sleep 0.1
	done
	return 1
}

sample_rss() {
	[[ -n "$SERVER_PID" ]] || return 0
	local rss
	rss="$(awk '/VmRSS/ {print $2}' "/proc/$SERVER_PID/status" 2>/dev/null || echo 0)"
	[[ -n "$rss" && "$rss" -gt "$PEAK_RSS_KB" ]] && PEAK_RSS_KB=$rss
	return 0
}

start_server
if ! wait_server; then
	echo "Soak failed: server did not become ready" >&2
	tail -20 "$SERVER_LOG" 2>/dev/null | cut -c1-240 >&2 || true
	(( JSON )) && emit_error_json "server_not_ready" "server did not become ready"
	exit 1
fi

while :; do
	now="$(date +%s)"
	elapsed=$((now - START_EPOCH))
	[[ $elapsed -ge $DURATION_S ]] && break
	ROUNDS=$((ROUNDS + 1))

	if ! kill -0 "$SERVER_PID" 2>/dev/null; then
		if [[ $((now - LAST_RESTART)) -ge 3600 ]]; then
			RESTARTS=$((RESTARTS + 1))
			LAST_RESTART=$now
			start_server
			if ! wait_server; then
				echo "Soak failed: server did not restart" >&2
				(( JSON )) && emit_error_json "server_restart_failed" "server did not restart"
				exit 1
			fi
		else
			echo "Soak failed: server crashed twice within an hour" >&2
			(( JSON )) && emit_error_json "server_crash_loop" "server crashed twice within an hour"
			exit 1
		fi
	fi

	pids=()
	for i in 1 2 3 4; do
		name="soak-${ROUNDS}-${i}"
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_client.tscn -- \
			--soak --hold-seconds "$HOLD_S" --port "$PORT" --name "$name" >"$OUT/client-${ROUNDS}-${i}.log" 2>&1 &
		pids+=("$!")
	done
	for i in "${!pids[@]}"; do
		if wait "${pids[$i]}"; then
			CLIENTS_OK=$((CLIENTS_OK + 1))
		else
			CLIENTS_FAILED=$((CLIENTS_FAILED + 1))
		fi
	done
	sample_rss
	sleep 1
done

CHECKSUM="$(grep -oE 'checksum=[0-9a-f]{16}' "$SERVER_LOG" | tail -1 | cut -d= -f2 || true)"
python3 - "$REPORT_JSON" "$REPORT_MD" "$HOURS" "$ROUNDS" "$CLIENTS_OK" "$CLIENTS_FAILED" \
	"$RESTARTS" "$PEAK_RSS_KB" "$CHECKSUM" "$OUT" "$JSON" <<'PY'
import json
import sys
from pathlib import Path

(json_path, md_path, hours, rounds, ok, failed, restarts, peak_rss, checksum, out, json_mode) = sys.argv[1:]
data = {
    "hours": float(hours),
    "rounds": int(rounds),
    "clients_ok": int(ok),
    "clients_failed": int(failed),
    "server_restarts": int(restarts),
    "peak_rss_mb": round(int(peak_rss) / 1024.0, 1),
    "final_checksum": checksum,
    "status": "ok" if int(failed) == 0 else "failed",
}
Path(json_path).write_text(json.dumps(data, indent=2) + "\n")
Path(md_path).write_text(
    "# Four-player soak\n\n"
    f"- Duration: {hours} h ({rounds} rounds)\n"
    f"- Clients: {ok} ok / {failed} failed\n"
    f"- Server restarts: {restarts}\n"
    f"- Peak server RSS: {data['peak_rss_mb']} MB\n"
    f"- Final checksum: {checksum or 'n/a'}\n"
    f"- Status: **{data['status']}**\n\n"
    f"Logs: `{out}`\n"
)
if json_mode == "1":
    print(json.dumps(data, separators=(",", ":"), sort_keys=True))
else:
    print(f"SOAK_24H status={data['status']} rounds={rounds} ok={ok} failed={failed} restarts={restarts} report={json_path}")
PY
EMITTED=1

if [[ $SMOKE -eq 1 && $JSON -eq 0 ]]; then
	echo "SOAK_24H_SMOKE status=ok clients=4 server=ok report=$REPORT_JSON"
fi
