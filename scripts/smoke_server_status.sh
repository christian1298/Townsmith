#!/usr/bin/env bash
# Smoke for the operator `--status` command and listener heartbeat (docs/104).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER="${TOWNSMITH_SERVER:-$ROOT/target/debug/townsmith-server}"

if [[ ! -x "$SERVER" ]]; then
	cargo build -q -p townsmith-server --manifest-path "$ROOT/Cargo.toml"
	SERVER="$ROOT/target/debug/townsmith-server"
fi

DIR="$(mktemp -d)"
PID=""
cleanup() {
	if [[ -n "$PID" ]] && kill -0 "$PID" 2>/dev/null; then
		kill -TERM "$PID" 2>/dev/null || true
		wait "$PID" 2>/dev/null || true
	fi
	rm -rf "$DIR"
}
trap cleanup EXIT

SAVE="$DIR/world.json"
STATUS="$DIR/status.json"
LOG="$DIR/server.log"

"$SERVER" --listen 0 --save "$SAVE" --status-file "$STATUS" >"$LOG" 2>&1 &
PID=$!

for _ in $(seq 1 200); do
	if grep -q '^SERVER_LISTEN status=ok address=' "$LOG" && [[ -s "$STATUS" ]]; then
		break
	fi
	if ! kill -0 "$PID" 2>/dev/null; then
		echo "server exited before binding:" >&2
		cat "$LOG" >&2
		exit 1
	fi
	sleep 0.05
done

if ! grep -q '^SERVER_LISTEN status=ok address=' "$LOG"; then
	echo "server did not print SERVER_LISTEN:" >&2
	cat "$LOG" >&2
	exit 1
fi
if [[ ! -s "$STATUS" ]]; then
	echo "heartbeat was not written: $STATUS" >&2
	cat "$LOG" >&2
	exit 1
fi

set +e
OK_OUT="$("$SERVER" --status --status-file "$STATUS")"
OK_CODE=$?
set -e
if [[ $OK_CODE -ne 0 ]]; then
	echo "fresh status exited $OK_CODE: $OK_OUT" >&2
	exit 1
fi
if [[ "$OK_OUT" != SERVER_STATUS\ status=ok\ * ]]; then
	echo "fresh status marker mismatch: $OK_OUT" >&2
	exit 1
fi
if [[ "$OK_OUT" != *" tick="*" day="*" clients="*" agents="*" cohorts="*" population="*" tps="*" save="* ]]; then
	echo "fresh status is missing fields: $OK_OUT" >&2
	exit 1
fi
if [[ ! "$OK_OUT" =~ \ pid=[0-9]+\ pid_alive=(true|false|-)\ tps_window_size=[0-9]+\ tps_samples=[0-9]+\ tps_avg=(-|[0-9.]+)\ tps_min=(-|[0-9.]+)\ tps_max=(-|[0-9.]+)\ save_footprint=(ok|partial|unset|unavailable)\ save_primary_bytes=(-|[0-9]+)\ save_backup_count=(-|[0-9]+)\ save_backup_bytes=(-|[0-9]+)\ save_total_bytes=(-|[0-9]+)\ save_footprint_reason=(-|[a-z_]+)\ save_footprint_files=[0-9]+\ content=(base|live|-)\ content_pack=([^ ]+)\ content_version=([^ ]+)\ content_checksum=([^ ]+)\ auth=(true|false|-)\ bans_configured=(true|false|-)\ tls_enabled=(true|false|-)$ ]]; then
	echo "fresh status is missing pid/trend/footprint/identity fields: $OK_OUT" >&2
	exit 1
fi
if [[ "$OK_OUT" != *" content=base content_pack=- content_version=- content_checksum=- auth=false bans_configured=false tls_enabled=false" ]]; then
	echo "base listener identity fields mismatch: $OK_OUT" >&2
	exit 1
fi

JSON_OUT="$("$SERVER" --status --json --status-file "$STATUS")"
python3 - "$JSON_OUT" "$PID" <<'PY'
import json
import sys

data = json.loads(sys.argv[1])
server_pid = int(sys.argv[2])
required = [
    "status", "version", "commit", "tick", "day", "clients", "agents",
    "cohorts", "population", "tps", "save", "uptime", "bytes",
    "last_save_unix", "pid", "pid_alive", "tps_window_size", "tps_samples",
    "tps_avg", "tps_min", "tps_max", "save_footprint", "content", "auth",
    "bans_configured", "tls_enabled",
]
missing = [key for key in required if key not in data]
if missing:
    raise SystemExit(f"json missing keys: {missing}")
if data["status"] != "ok":
    raise SystemExit(f"json status is {data['status']!r}")
for key in ("tick", "day", "clients", "agents", "cohorts", "population", "uptime"):
    if not isinstance(data[key], int):
        raise SystemExit(f"{key} is not an integer: {data[key]!r}")
if not isinstance(data["tps"], (int, float)):
    raise SystemExit(f"tps is not numeric: {data['tps']!r}")
if not isinstance(data["save"], str) or not data["save"]:
    raise SystemExit(f"save is not a name: {data['save']!r}")
if data["pid"] != server_pid:
    raise SystemExit(f"pid {data['pid']!r} != server pid {server_pid}")
if data["pid_alive"] is not True:
    raise SystemExit(f"pid_alive is not true for the live server: {data['pid_alive']!r}")
if data["tps_window_size"] != 12:
    raise SystemExit(f"unexpected tps_window_size: {data['tps_window_size']!r}")
samples = data["tps_samples"]
if not isinstance(samples, int) or not 0 <= samples <= data["tps_window_size"]:
    raise SystemExit(f"tps_samples out of bounds: {samples!r}")
for key in ("tps_avg", "tps_min", "tps_max"):
    value = data[key]
    if samples == 0:
        if value is not None:
            raise SystemExit(f"{key} must be null while the window is empty: {value!r}")
    elif not isinstance(value, (int, float)):
        raise SystemExit(f"{key} is not numeric with samples={samples}: {value!r}")
footprint = data["save_footprint"]
if not isinstance(footprint, dict):
    raise SystemExit(f"save_footprint is not an object: {footprint!r}")
for key in (
    "status", "reason", "save_path", "directory", "primary_bytes",
    "backup_count", "backup_bytes", "total_bytes", "files",
):
    if key not in footprint:
        raise SystemExit(f"save_footprint missing key: {key}")
if footprint["status"] not in ("ok", "partial", "unset", "unavailable"):
    raise SystemExit(f"unexpected footprint status: {footprint['status']!r}")
if not isinstance(footprint["files"], list):
    raise SystemExit(f"save_footprint.files is not a list: {footprint['files']!r}")
if len(footprint["files"]) > 12:
    raise SystemExit(f"save_footprint.files is not bounded: {len(footprint['files'])}")
for row in footprint["files"]:
    for key in ("role", "name", "path", "bytes", "error"):
        if key not in row:
            raise SystemExit(f"save_footprint row missing key: {key}")

content = data["content"]
if not isinstance(content, dict) or content.get("kind") != "base":
    raise SystemExit(f"base content identity mismatch: {content!r}")
for key in ("pack", "version", "checksum"):
    if key not in content or content[key] is not None:
        raise SystemExit(f"base content {key} must be null: {content[key]!r}")
if data["auth"] is not False or data["bans_configured"] is not False or data["tls_enabled"] is not False:
    raise SystemExit(
        f"base auth/bans/tls mismatch: {data['auth']!r} {data['bans_configured']!r} {data['tls_enabled']!r}"
    )
PY

MISSING_OUT="$(mktemp)"
set +e
"$SERVER" --status --status-file "$DIR/missing.json" >"$MISSING_OUT"
MISSING_CODE=$?
set -e
if [[ $MISSING_CODE -ne 1 ]]; then
	echo "missing heartbeat must exit 1, got $MISSING_CODE" >&2
	cat "$MISSING_OUT" >&2
	rm -f "$MISSING_OUT"
	exit 1
fi
if ! grep -q '^SERVER_STATUS status=partial ' "$MISSING_OUT"; then
	echo "missing heartbeat must be partial:" >&2
	cat "$MISSING_OUT" >&2
	rm -f "$MISSING_OUT"
	exit 1
fi
rm -f "$MISSING_OUT"

kill -TERM "$PID" 2>/dev/null || true
wait "$PID" 2>/dev/null || true
PID=""

# Age the surviving heartbeat past the freshness window.
touch -d '1 minute ago' "$STATUS"

set +e
STALE_OUT="$("$SERVER" --status --status-file "$STATUS")"
STALE_CODE=$?
set -e
if [[ $STALE_CODE -ne 1 ]]; then
	echo "stale heartbeat must exit 1, got $STALE_CODE: $STALE_OUT" >&2
	exit 1
fi
if [[ "$STALE_OUT" != SERVER_STATUS\ status=partial\ * ]]; then
	echo "stale heartbeat marker mismatch: $STALE_OUT" >&2
	exit 1
fi

set +e
"$SERVER" --status=1 >/dev/null 2>&1
USAGE_CODE=$?
set -e
if [[ $USAGE_CODE -ne 2 ]]; then
	echo "usage error must exit 2, got $USAGE_CODE" >&2
	exit 1
fi

echo 'SERVER_STATUS_SMOKE status=ok ok=1 partial=1 json=1 stale=1'
