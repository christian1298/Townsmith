#!/usr/bin/env bash
set -euo pipefail

# TLS 3D multiplayer world client smoke.
#
# Mints one throwaway development certificate with `scripts/gen_dev_tls.sh`,
# starts a fresh `townsmith-server --listen 0 --tls-cert … --tls-key …
# --sessions 1` per run, binds the OS-assigned port from the server's
# `SERVER_LISTEN` line, and runs `godot/mp_world_client.tscn --tls --ca …
# --tls-smoke` headlessly. The client sends hello, six deterministic
# place_road commands, a 96 m interest view, renders the bounded interest view
# in 3D, probes the zero/narrow 16 m viewport, and disconnects — all over
# `StreamPeerTLS` with the certificate from `--ca` as the only trust anchor.
#
# Each run must print the unchanged plain-path pins plus exactly one new TLS
# line before `MP_WORLD_CLIENT_DONE`:
#   MP_WORLD_TLS status=ok handshake=ok roads=6 buildings=4 truncated=false \
#     server_name=localhost
#   MP_WORLD_CLIENT status=ok tick=6 population=3277 balance=100000 roads=6 \
#     buildings=4 ... checksum=6a238e448b0d0d76 \
#     road_checksum=48aff8a44b921666 building_checksum=a98d781faa5c1d5b ...
#   MP_WORLD_CLIENT_DONE status=ok ... frames_sent=10 frames_received=12
#
# The two marker files must be identical. Readiness is a bounded poll of the
# server log; there are no fixed sleeps. This is a debug transport/render
# integration, not a production TLS deployment, a benchmark, or the 1M gate.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if ! command -v openssl >/dev/null 2>&1; then
	echo "openssl not found; it is required to mint the development certificate" >&2
	exit 2
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-world-tls.XXXXXX")"
TLS_DIR="$WORK_DIR/tls"
SERVER_LOG="$WORK_DIR/server.log"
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

# `gen_dev_tls.sh` mints the localhost pair and tolerates a filesystem that
# reports 0777 for every file (it only checks modes when they are honored).
"$ROOT/scripts/gen_dev_tls.sh" --out "$TLS_DIR" --quiet
SERVER_CERT="$TLS_DIR/cert.pem"
SERVER_KEY="$TLS_DIR/key.pem"
if [[ ! -s "$SERVER_CERT" || ! -s "$SERVER_KEY" ]]; then
	echo "TLS world client smoke failed: gen_dev_tls.sh did not produce a pair" >&2
	exit 1
fi

cargo build --quiet --manifest-path "$ROOT/Cargo.toml" -p townsmith-server
SERVER_BIN="$ROOT/target/debug/townsmith-server"

# Godot may import the project cache on the first headless run. Warm it once so
# the two measured runs have identical output. The scene does not use the
# GDExtension, so unrelated editor-scene parse errors while the extension is
# absent must not fail this render smoke.
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
fi

# wait_for_log LOG PID NEEDLE SECONDS
#
# Polls the log until NEEDLE appears. Fails as soon as the server process is
# gone without writing it, so a bind failure or early exit is reported instead
# of waiting out the deadline.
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

# wait_for_exit PID SECONDS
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

# start_server: `--listen 0` lets the OS pick the port; the actual address is
# read back from the readiness line instead of guessing a free port. Sets the
# globals `SERVER_PID` and `SERVER_PORT` (never echo from a subshell, or the
# PID would be lost to the caller).
start_server() {
	: >"$SERVER_LOG"
	"$SERVER_BIN" --listen 0 --tls-cert "$SERVER_CERT" --tls-key "$SERVER_KEY" \
		--sessions 1 >"$SERVER_LOG" 2>&1 &
	SERVER_PID=$!
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_TLS status=ok alpn=townsmith/1" 10
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok address=" 10
	SERVER_PORT="$(sed -n 's/^SERVER_LISTEN status=ok address=127\.0\.0\.1:\([0-9]\{1,5\}\) .*/\1/p' "$SERVER_LOG" | tail -1)"
	if [[ -z "$SERVER_PORT" ]]; then
		echo "TLS world client smoke failed: could not read the bound port" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
}

TLS_MARKER="MP_WORLD_TLS status=ok handshake=ok roads=6 buildings=4 truncated=false server_name=localhost"

# run_block NAME PREFIX
run_block() {
	local name="$1"
	local prefix="$2"
	local port
	local output
	local godot_status
	local main_line
	local zero_line
	local pause_line
	local a11y_line
	local revision_line
	local deltas_line
	local done_line
	local tls_line
	local tls_line_number
	local done_line_number

	start_server
	port="$SERVER_PORT"

	set +e
	output="$(timeout 60s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--tls --ca "$SERVER_CERT" --tls-smoke --port "$port" 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "TLS world client smoke ($name) failed: Godot exited with status $godot_status" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_CLIENT status=fail ' <<<"$output"; then
		echo "TLS world client smoke ($name) failed: client reported a failure" >&2
		exit 1
	fi

	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' <<<"$output" | tail -1 || true)"
	zero_line="$(grep '^MP_WORLD_CLIENT_ZERO status=ok ' <<<"$output" | tail -1 || true)"
	pause_line="$(grep '^MP_WORLD_PAUSE status=ok ' <<<"$output" | tail -1 || true)"
	a11y_line="$(grep '^MP_WORLD_A11Y status=ok ' <<<"$output" | tail -1 || true)"
	revision_line="$(grep '^MP_INTEREST_REVISION status=ok ' <<<"$output" | tail -1 || true)"
	deltas_line="$(grep '^MP_PLACEMENT_DELTAS status=ok ' <<<"$output" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$output" | tail -1 || true)"
	tls_line="$(grep '^MP_WORLD_TLS ' <<<"$output" | tail -1 || true)"

	if [[ -z "$main_line" || -z "$zero_line" || -z "$pause_line" || -z "$a11y_line" || -z "$revision_line" || -z "$deltas_line" || -z "$done_line" ]]; then
		echo "TLS world client smoke ($name) failed: missing main, zero, pause, a11y, revision, deltas, or done marker" >&2
		exit 1
	fi
	if [[ "$(grep -c '^MP_WORLD_TLS status=ok ' <<<"$output" || true)" -ne 1 ]]; then
		echo "TLS world client smoke ($name) failed: expected exactly one MP_WORLD_TLS marker" >&2
		exit 1
	fi
	if [[ "$tls_line" != "$TLS_MARKER" ]]; then
		echo "TLS world client smoke ($name) TLS marker mismatch: $tls_line" >&2
		exit 1
	fi

	# The TLS line must appear before the done line (the transport assertion is
	# part of the completed exchange, not a postscript).
	tls_line_number="$(grep -n '^MP_WORLD_TLS status=ok ' <<<"$output" | head -1 | cut -d: -f1)"
	done_line_number="$(grep -n '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$output" | head -1 | cut -d: -f1)"
	if [[ -z "$tls_line_number" || -z "$done_line_number" || "$tls_line_number" -ge "$done_line_number" ]]; then
		echo "TLS world client smoke ($name) failed: MP_WORLD_TLS is not before MP_WORLD_CLIENT_DONE" >&2
		exit 1
	fi

	if [[ "$(grep -c '^MP_WORLD_PAUSE status=ok ' <<<"$output" || true)" -ne 1 ]]; then
		echo "TLS world client smoke ($name) failed: expected exactly one MP_WORLD_PAUSE marker" >&2
		exit 1
	fi
	if [[ "$(grep -c '^MP_WORLD_A11Y status=ok ' <<<"$output" || true)" -ne 1 ]]; then
		echo "TLS world client smoke ($name) failed: expected exactly one MP_WORLD_A11Y marker" >&2
		exit 1
	fi
	if [[ "$(grep -c '^MP_INTEREST_REVISION status=ok ' <<<"$output" || true)" -ne 1 ]]; then
		echo "TLS world client smoke ($name) failed: expected exactly one MP_INTEREST_REVISION marker" >&2
		exit 1
	fi
	if [[ "$(grep -c '^MP_PLACEMENT_DELTAS status=ok ' <<<"$output" || true)" -ne 1 ]]; then
		echo "TLS world client smoke ($name) failed: expected exactly one MP_PLACEMENT_DELTAS marker" >&2
		exit 1
	fi

	# The plain-path pins are unchanged over TLS: only the transport differs, so
	# the world checksums, render checksums, and frame counts must not move.
	if [[ ! "$main_line" =~ ^MP_WORLD_CLIENT\ status=ok\ tick=6\ population=3277\ balance=100000\ roads=6\ buildings=4\ truncated=false\ buildings_truncated=false\ checksum=6a238e448b0d0d76\ road_checksum=48aff8a44b921666\ building_checksum=a98d781faa5c1d5b\ rendered_roads=6\ rendered_buildings=4\ center=0\.0,0\.0\ radius=96\.0\ session=session-[0-9a-f]{16}$ ]]; then
		echo "TLS world client smoke ($name) main marker mismatch: $main_line" >&2
		exit 1
	fi
	if [[ ! "$zero_line" =~ ^MP_WORLD_CLIENT_ZERO\ status=ok\ tick=6\ population=3277\ balance=100000\ roads=0\ buildings=0\ truncated=false\ buildings_truncated=false\ checksum=6a238e448b0d0d76\ rendered_roads=0\ rendered_buildings=0\ center=32\.0,32\.0\ radius=16\.0$ ]]; then
		echo "TLS world client smoke ($name) zero marker mismatch: $zero_line" >&2
		exit 1
	fi
	if [[ ! "$pause_line" =~ ^MP_WORLD_PAUSE\ status=ok\ checks=6\ paused=false$ ]]; then
		echo "TLS world client smoke ($name) pause marker mismatch: $pause_line" >&2
		exit 1
	fi
	if [[ ! "$a11y_line" =~ ^MP_WORLD_A11Y\ status=ok\ checks=9$ ]]; then
		echo "TLS world client smoke ($name) a11y marker mismatch: $a11y_line" >&2
		exit 1
	fi
	if [[ ! "$revision_line" =~ ^MP_INTEREST_REVISION\ status=ok\ buildings=4\ edited=0$ ]]; then
		echo "TLS world client smoke ($name) interest-revision marker mismatch: $revision_line" >&2
		exit 1
	fi
	if [[ ! "$deltas_line" =~ ^MP_PLACEMENT_DELTAS\ status=ok\ deltas=0\ revision=0$ ]]; then
		echo "TLS world client smoke ($name) placement-deltas marker mismatch: $deltas_line" >&2
		exit 1
	fi
	# The final `goodbye` races the server's close_notify: mbedTLS may hand the
	# buffered frame back (10 sent / 12 received) or lose it behind the close
	# (10 sent / 11 received). Both teardowns are complete — every command
	# response up to the goodbye is still asserted, and the server log below
	# pins the accepted 10-command session.
	if [[ ! "$done_line" =~ ^MP_WORLD_CLIENT_DONE\ status=ok\ session=session-[0-9a-f]{16}\ tick=6\ frames_sent=10\ frames_received=(11|12)$ ]]; then
		echo "TLS world client smoke ($name) done marker mismatch: $done_line" >&2
		exit 1
	fi

	printf '%s\n' "$tls_line" >"$prefix.tls"

	# Ten commands and twelve responses, the same as the plain path: the TLS
	# listener hands the same frames to the same executor.
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=10 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=10 " "$SERVER_LOG"; then
		echo "TLS world client smoke ($name) failed: server did not report one 10-command session" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
	if ! grep -q "SERVER_TLS status=ok alpn=townsmith/1" "$SERVER_LOG"; then
		echo "TLS world client smoke ($name) failed: server did not report the TLS listener" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
}

run_block first "$WORK_DIR/first"
run_block second "$WORK_DIR/second"

if ! diff -u "$WORK_DIR/first.tls" "$WORK_DIR/second.tls"; then
	echo "TLS world client smoke failed: TLS markers differ between runs" >&2
	exit 1
fi

echo "MP_WORLD_TLS_SMOKE status=ok runs=2"
