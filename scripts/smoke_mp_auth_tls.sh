#!/usr/bin/env bash
set -euo pipefail

# Authenticated protocol probe over TLS.
#
# Mints a dev certificate pair, provisions one account, starts a server with
# `--accounts --tls-cert --tls-key`, and runs the headless Godot probe with
# `--reconnect --auth ACCOUNT:PASSWORD --tls --ca`.
# The client must:
#   - see `auth.required` for a plain `hello`,
#   - join with `auth_join`, receive a token, and finish the normal probe,
#   - resume with the token and receive a rotated token,
#   - replay the first token on a third connection and be refused with
#     `resume.revoked`.
# The TLS run must also print exactly one `MP_CLIENT_TLS_AUTH` line. Two
# identical runs are required. There are no fixed sleeps.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# The account store must be 0600; some mounts (for example a FUSE workspace)
# ignore chmod, so keep credentials on a chmod-honoring temp filesystem.
SMOKE_DIR="$(TMPDIR=/var/tmp mktemp -d 2>/dev/null || mktemp -d)"
SERVER_PID=""
SERVER_LOG=""

cleanup() {
	if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
		kill "$SERVER_PID" 2>/dev/null || true
	fi
	if [[ -n "$SERVER_PID" ]]; then
		wait "$SERVER_PID" 2>/dev/null || true
	fi
	rm -rf "$SMOKE_DIR"
}
trap cleanup EXIT

pick_port() {
	if [[ -n "${1:-}" ]]; then
		printf '%s\n' "$1"
		return
	fi
	python3 - <<'PY'
import socket

with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
    probe.bind(("127.0.0.1", 0))
    print(probe.getsockname()[1])
PY
}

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

wait_for_exit() {
	python3 - "$1" "$2" <<'PY'
import os
import sys
import time

pid = int(sys.argv[1])
deadline = time.monotonic() + float(sys.argv[2])
while time.monotonic() < deadline:
    try:
        os.kill(pid, 0)
    except OSError:
        sys.exit(0)
    time.sleep(0.02)
print("timed out waiting for the server to exit", file=sys.stderr)
sys.exit(1)
PY
}

cargo build --quiet --manifest-path "$ROOT/Cargo.toml" -p townsmith-server
SERVER_BIN="$ROOT/target/debug/townsmith-server"
PASSWORD="smoke-password-123"
TLS_DIR="$SMOKE_DIR/tls"
"$ROOT/scripts/gen_dev_tls.sh" --out "$TLS_DIR" --quiet
SERVER_CERT="$TLS_DIR/cert.pem"
SERVER_KEY="$TLS_DIR/key.pem"
if [[ ! -s "$SERVER_CERT" || ! -s "$SERVER_KEY" ]]; then
	echo "auth TLS smoke failed: gen_dev_tls.sh did not produce a pair" >&2
	exit 1
fi

run_block() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local accounts="$SMOKE_DIR/accounts-$name.json"
	local output
	local status

	rm -f "$accounts"
	TOWNSMITH_ACCOUNT_PASSWORD="$PASSWORD" \
		"$SERVER_BIN" --account-add alice --accounts "$accounts" \
		>"$SMOKE_DIR/account-add-$name.log" 2>&1
	if ! grep -Eq '^SERVER_ACCOUNT_ADD account_id=local:[0-9a-f]+ name=alice accounts=1 status=ok ' \
		"$SMOKE_DIR/account-add-$name.log"; then
		echo "auth TLS smoke ($name) failed: account provisioning marker missing" >&2
		cat "$SMOKE_DIR/account-add-$name.log" >&2
		exit 1
	fi

	SERVER_LOG="$SMOKE_DIR/server-$name.log"
	: >"$SERVER_LOG"
	"$SERVER_BIN" --listen "$port" --sessions 3 --accounts "$accounts" \
		--tls-cert "$SERVER_CERT" --tls-key "$SERVER_KEY" \
		--save "$SMOKE_DIR/world-$name.json" >"$SERVER_LOG" 2>&1 &
	SERVER_PID=$!
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok" 10
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_AUTH status=ok accounts=1" 10
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_TLS status=ok" 10

	set +e
	output="$(timeout 90s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_client.tscn -- \
		--smoke --reconnect --auth "alice:$PASSWORD" --port "$port" \
		--tls --ca "$SERVER_CERT" 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $status -ne 0 ]]; then
		echo "auth TLS smoke ($name) failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -q '^MP_CLIENT status=fail ' <<<"$output"; then
		echo "auth TLS smoke ($name) failed: client reported a failure" >&2
		exit 1
	fi

	local auth_line reconnect_line tls_line
	auth_line="$(grep '^MP_CLIENT_AUTH status=ok ' <<<"$output" | tail -1 || true)"
	reconnect_line="$(grep '^MP_CLIENT_RECONNECT status=ok ' <<<"$output" | tail -1 || true)"
	tls_line="$(grep '^MP_CLIENT_TLS_AUTH status=ok ' <<<"$output" | tail -1 || true)"
	if [[ -z "$auth_line" || -z "$reconnect_line" || -z "$tls_line" ]]; then
		echo "auth TLS smoke ($name) failed: missing auth, reconnect, or TLS marker" >&2
		exit 1
	fi
	if [[ "$(grep -c '^MP_CLIENT_TLS_AUTH status=ok ' <<<"$output" || true)" -ne 1 ]]; then
		echo "auth TLS smoke ($name) failed: expected exactly one MP_CLIENT_TLS_AUTH marker" >&2
		exit 1
	fi
	if [[ ! "$tls_line" =~ ^MP_CLIENT_TLS_AUTH\ status=ok\ handshake=ok\ account_id=local:[0-9a-f]+\ player_id=[1-9][0-9]*\ token_rotated=true\ old_token=revoked\ frames_sent=[0-9]+\ frames_received=[0-9]+$ ]]; then
		echo "auth TLS smoke ($name) TLS marker mismatch: $tls_line" >&2
		exit 1
	fi
	if [[ "$(grep -c '^MP_CLIENT_AUTH status=ok ' <<<"$output" || true)" -ne 1 ]]; then
		echo "auth TLS smoke ($name) failed: expected exactly one MP_CLIENT_AUTH marker" >&2
		exit 1
	fi
	if [[ ! "$auth_line" =~ ^MP_CLIENT_AUTH\ status=ok\ account_id=local:[0-9a-f]+\ player_id=[1-9][0-9]*\ token_rotated=true\ auth_required=true\ old_token=revoked\ frames_sent=[0-9]+\ frames_received=[0-9]+$ ]]; then
		echo "auth smoke ($name) auth marker mismatch: $auth_line" >&2
		exit 1
	fi
	if [[ ! "$reconnect_line" =~ ^MP_CLIENT_RECONNECT\ status=ok\ resumed=true\ token=redacted\ session=session-[0-9a-f]+(-[0-9]+)?\ tick=[0-9]+\ snapshot_checksum=[0-9a-f]{16}\ frames_sent=[0-9]+\ frames_received=[0-9]+\ frames=[0-9]+$ ]]; then
		echo "auth smoke ($name) reconnect marker mismatch: $reconnect_line" >&2
		exit 1
	fi
	if grep -Eq 'smoke-password-123' <<<"$output"; then
		echo "auth TLS smoke ($name) failed: client output leaked the password" >&2
		exit 1
	fi

	printf '%s\n' "$auth_line" >"$prefix.auth"
	printf '%s\n' "$reconnect_line" >"$prefix.reconnect"
	printf '%s\n' "$tls_line" >"$prefix.tls"

	wait_for_exit "$SERVER_PID" 10
	wait "$SERVER_PID" 2>/dev/null || true
	SERVER_PID=""
	if ! grep -Eq 'SERVER_LISTEN status=ok sessions=3 ' "$SERVER_LOG"; then
		echo "auth TLS smoke ($name) failed: server did not report three sessions" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
}

FIRST_PORT="$(pick_port "${MP_AUTH_TLS_PORT:-}")"
SECOND_PORT="$(pick_port "${MP_AUTH_TLS_SECOND_PORT:-}")"
for _ in 1 2 3 4 5; do
	[[ "$SECOND_PORT" != "$FIRST_PORT" ]] && break
	SECOND_PORT="$(pick_port "")"
done
if [[ "$SECOND_PORT" == "$FIRST_PORT" ]]; then
	echo "auth TLS smoke failed: both runs selected port $FIRST_PORT" >&2
	exit 1
fi

run_block first "$FIRST_PORT" "$SMOKE_DIR/first"
run_block second "$SECOND_PORT" "$SMOKE_DIR/second"

if ! diff -u "$SMOKE_DIR/first.auth" "$SMOKE_DIR/second.auth"; then
	echo "auth TLS smoke failed: auth markers differ between runs" >&2
	exit 1
fi
if ! diff -u "$SMOKE_DIR/first.reconnect" "$SMOKE_DIR/second.reconnect"; then
	echo "auth TLS smoke failed: reconnect markers differ between runs" >&2
	exit 1
fi
if ! diff -u "$SMOKE_DIR/first.tls" "$SMOKE_DIR/second.tls"; then
	echo "auth TLS smoke failed: TLS markers differ between runs" >&2
	exit 1
fi

echo "MP_CLIENT_TLS_AUTH_SMOKE status=ok runs=2 accounts=1 token_rotated=true old_token=revoked"
