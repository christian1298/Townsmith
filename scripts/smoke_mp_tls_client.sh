#!/usr/bin/env bash
set -euo pipefail

# Pinned-CA TLS smoke: rustls listener <-> Godot StreamPeerTLS probe.
#
# Mints two independent self-signed ECDSA P-256 certificates with the same
# CN/SAN (so only the signing key differs), starts `townsmith-server --listen`
# with the first pair, and runs the headless Godot probe:
#   * positive: `--ca` is the server certificate -> handshake + v1 transcript
#   * negative: `--ca` is the other self-signed certificate -> handshake fails
# The positive run is repeated and both marker lines must be identical, which
# proves the transcript is deterministic and not tick-dependent. Readiness is a
# bounded poll of the server log; there are no fixed sleeps. The server is
# killed and the temp directory removed on exit.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if ! command -v openssl >/dev/null 2>&1; then
	echo "openssl not found; it is required to mint the probe certificates" >&2
	exit 2
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-tls-client.XXXXXX")"
SERVER_PID=""

stop_server() {
	if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
		kill "$SERVER_PID" 2>/dev/null || true
	fi
	if [[ -n "$SERVER_PID" ]]; then
		wait "$SERVER_PID" 2>/dev/null || true
	fi
	SERVER_PID=""
}

cleanup() {
	stop_server
	rm -rf "$WORK_DIR"
}
trap cleanup EXIT

SERVER_CERT="$WORK_DIR/server-cert.pem"
SERVER_KEY="$WORK_DIR/server-key.pem"
OTHER_CERT="$WORK_DIR/other-cert.pem"
OTHER_KEY="$WORK_DIR/other-key.pem"

# mint_cert PREFIX: self-signed P-256 leaf valid for localhost/127.0.0.1.
# Both certificates carry the same subject and SAN on purpose: a probe that
# accepted the wrong CA would still match the hostname, so only the pinned
# trust anchor can explain a refusal.
mint_cert() {
	local prefix="$1"
	openssl ecparam -name prime256v1 -genkey -noout -out "${prefix}-key.pem" 2>/dev/null
	openssl req -new -x509 -key "${prefix}-key.pem" -out "${prefix}-cert.pem" \
		-days 2 -sha256 -subj "/CN=localhost" \
		-addext "subjectAltName=DNS:localhost,IP:127.0.0.1" 2>/dev/null
}

mint_cert "$WORK_DIR/server"
mint_cert "$WORK_DIR/other"

if cmp -s "$SERVER_CERT" "$OTHER_CERT"; then
	echo "TLS client smoke failed: minted certificates are identical" >&2
	exit 1
fi

cargo build --manifest-path "$ROOT/Cargo.toml" -p townsmith-server >/dev/null
SERVER_BIN="$ROOT/target/debug/townsmith-server"

# Bind-then-close probe; the readiness loop tolerates the race.
pick_port() {
	python3 - <<'PY'
import socket

with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
    probe.bind(("127.0.0.1", 0))
    print(probe.getsockname()[1])
PY
}

# wait_for_log LOG PID NEEDLE SECONDS
wait_for_log() {
	python3 - "$1" "$2" "$3" "$4" <<'PY'
import os
import sys
import time

log_path, pid_text, needle, seconds = sys.argv[1:5]
pid = int(pid_text)
deadline = time.monotonic() + float(seconds)
while time.monotonic() < deadline:
    try:
        with open(log_path, "r", encoding="utf-8", errors="replace") as handle:
            if needle in handle.read():
                sys.exit(0)
    except OSError:
        pass
    try:
        os.kill(pid, 0)
    except OSError:
        print(f"server exited before reporting `{needle}`", file=sys.stderr)
        sys.exit(1)
    time.sleep(0.02)
print(f"timed out waiting for `{needle}`", file=sys.stderr)
sys.exit(1)
PY
}

# pick_closed_port: a loopback port with no listener. Bind-then-close an
# ephemeral port, then confirm a connect is refused before the probe runs so
# the case cannot silently point at the server.
pick_closed_port() {
	python3 - <<'PY'
import socket
import sys

for _ in range(20):
    probe = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    finally:
        probe.close()
    check = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        check.settimeout(0.25)
        if check.connect_ex(("127.0.0.1", port)) != 0:
            print(port)
            sys.exit(0)
    finally:
        check.close()
sys.exit(1)
PY
}

PORT="$(pick_port)"
if [[ -n "${MP_TLS_CLIENT_PORT:-}" ]]; then
	PORT="$MP_TLS_CLIENT_PORT"
fi
SERVER_LOG="$WORK_DIR/server.log"

# Serves sessions on a thread each, so the failed handshake stays isolated and
# the two positive runs reuse one process.
"$SERVER_BIN" --listen "$PORT" --tls-cert "$SERVER_CERT" --tls-key "$SERVER_KEY" \
	>"$SERVER_LOG" 2>&1 &
SERVER_PID=$!
wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_TLS status=ok alpn=townsmith/1" 10
wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok address=" 10

run_client() {
	timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_tls_client.tscn -- \
		"$@" 2>&1
}

# Positive run 1.
set +e
OUT_ONE="$(run_client --smoke --port "$PORT" --ca "$SERVER_CERT" --server-name localhost)"
STATUS_ONE=$?
set -e
printf '%s\n' "$OUT_ONE"
if [[ $STATUS_ONE -ne 0 ]]; then
	echo "TLS client smoke failed: positive probe exited with status $STATUS_ONE" >&2
	exit 1
fi

POSITIVE_MARKER="MP_TLS_CLIENT status=ok handshake=ok hello=ok ping=ok closed=1 frames_sent=3 frames_received=2 server_name=localhost"
if [[ "$(grep -c "$POSITIVE_MARKER" <<<"$OUT_ONE" || true)" != "1" ]]; then
	echo "TLS client smoke failed: expected exactly one positive marker" >&2
	exit 1
fi
if grep -q "^MP_TLS_CLIENT status=fail" <<<"$OUT_ONE"; then
	echo "TLS client smoke failed: positive probe reported a failure" >&2
	exit 1
fi

# Positive run 2: same process, same CA; the marker must be byte-identical.
set +e
OUT_TWO="$(run_client --smoke --port "$PORT" --ca "$SERVER_CERT" --server-name localhost)"
STATUS_TWO=$?
set -e
if [[ $STATUS_TWO -ne 0 ]]; then
	echo "TLS client smoke failed: repeat positive probe exited with status $STATUS_TWO" >&2
	exit 1
fi
if [[ "$(grep "$POSITIVE_MARKER" <<<"$OUT_TWO" || true)" != "$POSITIVE_MARKER" ]]; then
	echo "TLS client smoke failed: repeat positive marker differs" >&2
	diff <(grep "^MP_TLS_CLIENT " <<<"$OUT_ONE") <(grep "^MP_TLS_CLIENT " <<<"$OUT_TWO") >&2 || true
	exit 1
fi

# Negative: a valid self-signed certificate from a different key must be
# refused by the pinned CA.
set +e
OUT_BAD="$(run_client --smoke --expect-fail handshake --port "$PORT" --ca "$OTHER_CERT" --server-name localhost)"
STATUS_BAD=$?
set -e
printf '%s\n' "$OUT_BAD"
if [[ $STATUS_BAD -ne 0 ]]; then
	echo "TLS client smoke failed: negative probe exited with status $STATUS_BAD" >&2
	exit 1
fi
if [[ "$(grep -c '^MP_TLS_CLIENT status=ok handshake=fail reason=' <<<"$OUT_BAD" || true)" != "1" ]]; then
	echo "TLS client smoke failed: expected exactly one handshake=fail marker" >&2
	exit 1
fi
# The refusal must be observed inside the TLS handshake, not a TCP-level
# failure, local setup error, or timeout that happens to print the same status.
if ! grep -Eq '^MP_TLS_CLIENT status=ok handshake=fail reason=(certificate_rejected|handshake_closed)$' <<<"$OUT_BAD"; then
	echo "TLS client smoke failed: negative probe did not report a handshake-layer refusal" >&2
	exit 1
fi
if grep -q "^MP_TLS_CLIENT status=fail" <<<"$OUT_BAD"; then
	echo "TLS client smoke failed: negative probe reported status=fail" >&2
	exit 1
fi

# Closed port: `--expect-fail handshake` must NOT report the negative pass.
# Nothing is listening, so no handshake is attempted; the correct outcome is
# `status=fail`, which is what stops this case from passing for the wrong
# reason. The CA is valid, so only the missing listener can explain it.
CLOSED_PORT="$(pick_closed_port)"
set +e
OUT_CLOSED="$(run_client --smoke --expect-fail handshake --port "$CLOSED_PORT" --ca "$SERVER_CERT" --server-name localhost)"
STATUS_CLOSED=$?
set -e
printf '%s\n' "$OUT_CLOSED"
if [[ $STATUS_CLOSED -eq 0 ]]; then
	echo "TLS client smoke failed: closed-port probe exited 0 (false negative pass)" >&2
	exit 1
fi
if [[ "$(grep -c '^MP_TLS_CLIENT status=fail ' <<<"$OUT_CLOSED" || true)" != "1" ]]; then
	echo "TLS client smoke failed: closed-port probe must report exactly one status=fail marker" >&2
	exit 1
fi
if grep -q '^MP_TLS_CLIENT status=ok' <<<"$OUT_CLOSED"; then
	echo "TLS client smoke failed: closed-port probe claimed a handshake refusal" >&2
	exit 1
fi
if ! grep -Eq 'reason=tcp_(error|lost)|phase=tcp_connecting' <<<"$OUT_CLOSED"; then
	echo "TLS client smoke failed: closed-port probe did not report a TCP failure" >&2
	exit 1
fi

# The refusals are per-connection: the server kept serving and recorded them.
if ! grep -q "SERVER_TLS status=ok alpn=townsmith/1" "$SERVER_LOG"; then
	echo "TLS client smoke failed: server did not report the TLS listener" >&2
	cat "$SERVER_LOG" >&2
	exit 1
fi

stop_server

echo "MP_TLS_CLIENT_SMOKE status=ok positive=1 negative=1"
