#!/usr/bin/env bash
# Smoke for content and auth/bans/tls identity in the listener heartbeat and
# `--status [--json]` (docs/104 §2a). Deterministic, temp files, no sleeps.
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

STATUS="$DIR/status.json"
LOG="$DIR/server.log"
ACCOUNTS="$DIR/accounts.json"
BANS="$DIR/bans.json"
PACK_CHECKSUM="blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0"

# Empty validated account store; 0600 is required by the server on Unix.
umask 077
printf '%s' '{"format_version":1,"accounts":[]}' >"$ACCOUNTS"

"$SERVER" --listen 0 \
	--status-file "$STATUS" \
	--content-packs "$ROOT/content/mods" \
	--live-pack copper:age \
	--accounts "$ACCOUNTS" \
	--bans "$BANS" >"$LOG" 2>&1 &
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
if ! grep -q "^SERVER_AUTH status=ok accounts=0$" "$LOG"; then
	echo "auth startup marker missing:" >&2
	cat "$LOG" >&2
	exit 1
fi
if ! grep -q "^SERVER_BANS status=ok bans=0$" "$LOG"; then
	echo "bans startup marker missing:" >&2
	cat "$LOG" >&2
	exit 1
fi
if ! grep -q "^SERVER_CONTENT_LIVE pack=copper:age version=0.1.0 definitions=11 checksum=$PACK_CHECKSUM status=ok$" "$LOG"; then
	echo "live content startup marker missing:" >&2
	cat "$LOG" >&2
	exit 1
fi

# The heartbeat may be written once the listener thread starts; wait until
# the status command reports the live identity rather than sleeping a fixed
# amount.
IDENTITY_LINE=""
for _ in $(seq 1 200); do
	set +e
	OUT="$("$SERVER" --status --status-file "$STATUS" 2>/dev/null)"
	CODE=$?
	set -e
	if [[ $CODE -eq 0 && "$OUT" == *" content=live content_pack=copper:age content_version=0.1.0 content_checksum=$PACK_CHECKSUM auth=true bans_configured=true tls_enabled=false" ]]; then
		IDENTITY_LINE="$OUT"
		break
	fi
	if ! kill -0 "$PID" 2>/dev/null; then
		echo "server exited while waiting for identity heartbeat:" >&2
		cat "$LOG" >&2
		exit 1
	fi
	sleep 0.05
done
if [[ -z "$IDENTITY_LINE" ]]; then
	echo "live identity heartbeat was not reported: $OUT" >&2
	cat "$LOG" >&2
	exit 1
fi
if [[ "$IDENTITY_LINE" != "SERVER_STATUS status=ok "* ]]; then
	echo "live identity marker mismatch: $IDENTITY_LINE" >&2
	exit 1
fi

JSON_OUT="$("$SERVER" --status --json --status-file "$STATUS")"
python3 - "$JSON_OUT" "$PACK_CHECKSUM" <<'PY'
import json
import sys

data = json.loads(sys.argv[1])
checksum = sys.argv[2]
if data["status"] != "ok":
    raise SystemExit(f"json status is {data['status']!r}")
content = data["content"]
if not isinstance(content, dict):
    raise SystemExit(f"content is not an object: {content!r}")
if content.get("kind") != "live":
    raise SystemExit(f"content kind mismatch: {content!r}")
if content.get("pack") != "copper:age":
    raise SystemExit(f"content pack mismatch: {content!r}")
if content.get("version") != "0.1.0":
    raise SystemExit(f"content version mismatch: {content!r}")
if content.get("checksum") != checksum:
    raise SystemExit(f"content checksum mismatch: {content!r}")
if data["auth"] is not True:
    raise SystemExit(f"auth must be true: {data['auth']!r}")
if data["bans_configured"] is not True:
    raise SystemExit(f"bans_configured must be true: {data['bans_configured']!r}")
if data["tls_enabled"] is not False:
    raise SystemExit(f"tls_enabled must be false: {data['tls_enabled']!r}")
raw = json.dumps(data, sort_keys=True)
if "accounts" in raw and "local:" in raw:
    raise SystemExit("accounts/identity facts must not leak into status")
PY

kill -TERM "$PID" 2>/dev/null || true
wait "$PID" 2>/dev/null || true
PID=""

# A legacy heartbeat without the identity fields stays valid and reports
# explicit unknown values.
LEGACY="$DIR/legacy.status.json"
printf '%s' '{"format_version":1,"version":"9.9.9","commit":"abc1234","pid":1,"started_unix":100,"updated_unix":160,"tick":23,"day":4,"clients":3,"agents":0,"cohorts":0,"population":3277,"tps":2.5,"save_path":null,"save_bytes":null,"last_save_unix":null}' >"$LEGACY"
touch -d '1 minute ago' "$LEGACY"
set +e
LEGACY_OUT="$("$SERVER" --status --status-file "$LEGACY")"
LEGACY_CODE=$?
set -e
if [[ $LEGACY_CODE -ne 1 ]]; then
	echo "legacy heartbeat must be partial, got $LEGACY_CODE: $LEGACY_OUT" >&2
	exit 1
fi
if [[ "$LEGACY_OUT" != *" content=- content_pack=- content_version=- content_checksum=- auth=- bans_configured=- tls_enabled=-" ]]; then
	echo "legacy heartbeat identity fields mismatch: $LEGACY_OUT" >&2
	exit 1
fi

echo 'SERVER_STATUS_IDENTITY_SMOKE status=ok live=1 auth=1 bans=1 tls=0 legacy=1'
