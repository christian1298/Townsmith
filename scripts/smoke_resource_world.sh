#!/usr/bin/env bash
# Resource-pack application in the real 3D world scene.
#
# Runs `godot/mp_world_client.tscn --smoke --resource-packs <fixture>` twice
# against a fresh loopback server. The fixture directory has two packs: alpha
# supplies a valid `world/road` texture, beta declares `world/building` with an
# asset that is not on disk. The scene must report
#   RESOURCE_WORLD status=ok packs=2 keys=2 applied=1 missing=1
# exactly once per run, and both runs must print the identical marker. The
# existing world-client pins (server/road/building checksums and counts) must be
# unchanged, proving the override is presentation-only.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
TMP="${TMPDIR:-/tmp}"
PACKS="$ROOT/godot/tests/resource_packs/world"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

WORK="$(mktemp -d "$TMP/townsmith-resource-world.XXXXXX")"
SERVER_LOG="$WORK/server.log"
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
	rm -rf "$WORK"
}
trap cleanup EXIT

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	TMPDIR="$TMP" "$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
cargo build --quiet --manifest-path "$ROOT/Cargo.toml" -p townsmith-server

# Godot may import the project cache on the first headless run. Warm it once so
# the two measured runs are comparable.
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
fi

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

start_server() {
	local port="$1"
	: >"$SERVER_LOG"
	"$ROOT/target/debug/townsmith-server" --listen "$port" --sessions 1 >"$SERVER_LOG" 2>&1 &
	SERVER_PID=$!
	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok address=" 10
}

# run_once PREFIX
run_once() {
	local prefix="$1"
	local port
	local output
	local status
	local main_line
	local zero_line
	local resource_line

	port="$(pick_port)"
	start_server "$port"

	set +e
	output="$(timeout 60s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --port "$port" --resource-packs "$PACKS" 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $status -ne 0 ]]; then
		echo "resource world smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_CLIENT status=fail ' <<<"$output"; then
		echo "resource world smoke failed: client reported a failure" >&2
		exit 1
	fi

	resource_line="$(grep '^RESOURCE_WORLD status=ok ' <<<"$output" | tail -1 || true)"
	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' <<<"$output" | tail -1 || true)"
	zero_line="$(grep '^MP_WORLD_CLIENT_ZERO status=ok ' <<<"$output" | tail -1 || true)"

	if [[ "$(grep -c '^RESOURCE_WORLD status=ok ' <<<"$output" || true)" -ne 1 ]]; then
		echo "resource world smoke failed: expected exactly one RESOURCE_WORLD marker" >&2
		exit 1
	fi
	if [[ ! "$resource_line" =~ ^RESOURCE_WORLD\ status=ok\ packs=2\ keys=2\ applied=1\ missing=1$ ]]; then
		echo "resource world smoke failed: marker mismatch: $resource_line" >&2
		exit 1
	fi
	if [[ ! "$main_line" =~ ^MP_WORLD_CLIENT\ status=ok\ tick=6\ population=3277\ balance=100000\ roads=6\ buildings=4\ truncated=false\ buildings_truncated=false\ checksum=6a238e448b0d0d76\ road_checksum=48aff8a44b921666\ building_checksum=a98d781faa5c1d5b\ rendered_roads=6\ rendered_buildings=4\ center=0\.0,0\.0\ radius=96\.0\ session=session-[0-9a-f]{16}$ ]]; then
		echo "resource world smoke failed: world marker/checksums changed: $main_line" >&2
		exit 1
	fi
	if [[ ! "$zero_line" =~ ^MP_WORLD_CLIENT_ZERO\ status=ok\ tick=6\ population=3277\ balance=100000\ roads=0\ buildings=0\ truncated=false\ buildings_truncated=false\ checksum=6a238e448b0d0d76\ rendered_roads=0\ rendered_buildings=0\ center=32\.0,32\.0\ radius=16\.0$ ]]; then
		echo "resource world smoke failed: zero-view marker changed: $zero_line" >&2
		exit 1
	fi

	printf '%s\n' "$resource_line" >"$prefix.resource"
	printf '%s\n' "$main_line" >"$prefix.main"
	printf '%s\n' "$zero_line" >"$prefix.zero"

	wait_for_log "$SERVER_LOG" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=10 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=10 " "$SERVER_LOG"; then
		echo "resource world smoke failed: server did not report one 10-command session" >&2
		cat "$SERVER_LOG" >&2
		exit 1
	fi
}

run_once "$WORK/first"
run_once "$WORK/second"

diff -u "$WORK/first.resource" "$WORK/second.resource"
diff -u "$WORK/first.main" "$WORK/second.main"
diff -u "$WORK/first.zero" "$WORK/second.zero"

echo "RESOURCE_WORLD_SMOKE status=ok runs=2 packs=2 keys=2 applied=1 missing=1 checksum=6a238e448b0d0d76 road_checksum=48aff8a44b921666 building_checksum=a98d781faa5c1d5b"
