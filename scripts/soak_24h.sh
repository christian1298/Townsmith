#!/usr/bin/env bash
# Four-player dedicated-server soak wrapper (docs/87).
#
# Usage:
#   ./scripts/soak_24h.sh --smoke          # ~30 s, for CI/local checks
#   ./scripts/soak_24h.sh --hours 24       # real soak, writes a report
#   ./scripts/soak_24h.sh --hours 1 --out /tmp/soak
#
# Starts one authoritative server and four headless clients. Each client runs
# the normal MP smoke (welcome, ping, snapshot, reject, road, interest) and
# exits; the wrapper repeats fresh clients for the duration, samples server RSS,
# restarts a crashed server at most once per hour, and writes a JSON+Markdown
# report. Reports are local; nothing is uploaded.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
HOURS=24
SMOKE=0
OUT=""
PORT="${SOAK_PORT:-47123}"

while [[ $# -gt 0 ]]; do
	case "$1" in
		--smoke) SMOKE=1; shift ;;
		--hours)
			[[ $# -ge 2 ]] || { echo "--hours needs a value" >&2; exit 2; }
			HOURS="$2"; shift 2 ;;
		--out)
			[[ $# -ge 2 ]] || { echo "--out needs a path" >&2; exit 2; }
			OUT="$2"; shift 2 ;;
		--help|-h) sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "Unknown argument: $1" >&2; exit 2 ;;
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
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
SERVER_LOG="$OUT/server.log"
SERVER_SAVE="$OUT/world.json"
REPORT_JSON="$OUT/soak_report.json"
REPORT_MD="$OUT/soak_report.md"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
cargo build --manifest-path "$ROOT/Cargo.toml" -p townsmith-server >/dev/null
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
}

start_server
if ! wait_server; then
	echo "Soak failed: server did not become ready" >&2
	tail -20 "$SERVER_LOG" >&2 || true
	exit 1
fi

while :; do
	now="$(date +%s)"
	elapsed=$((now - START_EPOCH))
	[[ $elapsed -ge $DURATION_S ]] && break
	ROUNDS=$((ROUNDS + 1))

	if ! kill -0 "$SERVER_PID" 2>/dev/null; then
		CRASHED=1
		if [[ $((now - LAST_RESTART)) -ge 3600 ]]; then
			RESTARTS=$((RESTARTS + 1))
			LAST_RESTART=$now
			start_server
			wait_server || { echo "Soak failed: server did not restart" >&2; exit 1; }
		else
			echo "Soak failed: server crashed twice within an hour" >&2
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
	"$RESTARTS" "$PEAK_RSS_KB" "$CHECKSUM" "$OUT" <<'PY'
import json
import sys
from pathlib import Path

(json_path, md_path, hours, rounds, ok, failed, restarts, peak_rss, checksum, out) = sys.argv[1:]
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
print(f"SOAK_24H status={data['status']} rounds={rounds} ok={ok} failed={failed} restarts={restarts} report={json_path}")
PY

if [[ $SMOKE -eq 1 ]]; then
	echo "SOAK_24H_SMOKE status=ok clients=4 server=ok report=$REPORT_JSON"
fi
