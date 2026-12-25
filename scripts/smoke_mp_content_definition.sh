#!/usr/bin/env bash
set -euo pipefail

# 3D multiplayer structured content-definition smoke
# (`--content-definition-script`, D-045).
#
# Starts a fresh `townsmith-server --listen PORT --sessions 1 --role mayor`
# with the committed `copper:age` live pack (`--content-packs content/mods
# --live-pack copper:age`) and a temporary save path, then runs
# `godot/mp_world_client.tscn --smoke` with one scripted query list:
#   - all six definition kinds found with full structured `definition` values,
#     `source=live`, name keys, and `copper:age`/`0.1.0` provenance;
#   - one missing id with every structured field null;
#   - one syntactically valid unknown kind rejected deterministically with
#     `content.definition_kind`.
# The client sends the queries one at a time after welcome, validates replies
# in order, prints `MP_CONTENT_DEFINITION ...`, then runs the unchanged
# road/interest flow and `MP_WORLD_CLIENT_DONE`.
#
# Each run must print:
#   MP_CONTENT_DEFINITION status=ok queries=8 found=6 missing=1 bad_kind=1 \
#     fields=1 pack=copper:age pack_version=0.1.0 checksum=<16 hex>
#   MP_WORLD_CLIENT status=ok ... tick=6 ... roads=6 buildings=4 ... \
#     checksum=<same baseline 16 hex> road_checksum=48aff8a44b921666 \
#     building_checksum=a98d781faa5c1d5b ...
#   MP_WORLD_CLIENT_DONE status=ok ... tick=6 frames_sent=18 frames_received=20
#
# The first run uses `--content-definition-script`; the second uses the
# repeatable `--content-definition kind:id` flag form with the same ordered
# queries. The two runs must produce identical markers/content checksums, and
# the server must report the same tick and world checksum (proving the
# read-only queries never advanced the tick or mutated the world). Seven fail-fast
# probes cover malformed kinds/ids/tokens, unknown/duplicate flags, duplicate
# queries, and a missing value before any socket opens. This is a debug client
# integration, not a production content browser or benchmark gate.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
CONTENT_SCRIPT="materials:copper:copper_ingot;props:copper:smelting_furnace;rooms:copper:smelter_floor;recipes:copper:smelt_copper_ingot;buildings:copper:smelter_house;tech:copper:copper_smelting;materials:copper:absent;unknown:copper:smelter_house"
LIVE_MARKER="SERVER_CONTENT_LIVE pack=copper:age version=0.1.0 definitions=11 checksum=blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0 status=ok"
CONTENT_CONTRACT='^MP_CONTENT_DEFINITION status=ok queries=8 found=6 missing=1 bad_kind=1 fields=1 pack=copper:age pack_version=0\.1\.0 checksum=[0-9a-f]{16}$'
MAIN_CONTRACT='^MP_WORLD_CLIENT status=ok tick=6 population=3277 balance=100000 roads=6 buildings=4 truncated=false buildings_truncated=false checksum=[0-9a-f]{16} road_checksum=48aff8a44b921666 building_checksum=a98d781faa5c1d5b rendered_roads=6 rendered_buildings=4 center=0\.0,0\.0 radius=96\.0 session=session-[0-9a-f]{16}(-[0-9]+)?$'
DONE_CONTRACT='^MP_WORLD_CLIENT_DONE status=ok session=session-[0-9a-f]{16}(-[0-9]+)? tick=6 frames_sent=18 frames_received=20$'

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

cargo build --quiet --manifest-path "$ROOT/Cargo.toml" -p townsmith-server

# Warm the project cache once on a fresh worktree so both measured runs have
# identical output.
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
fi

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

SMOKE_DIR="$(mktemp -d)"
SERVER_LOG=""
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
	rm -rf "$SMOKE_DIR"
}
trap cleanup EXIT

# run_block NAME PORT PREFIX
run_block() {
	local name="$1"
	local port="$2"
	local prefix="$3"
	local log="$SMOKE_DIR/$name.server.log"
	local xdg="$SMOKE_DIR/$name.xdg"
	local save="$SMOKE_DIR/$name.world.json"
	local output
	local godot_status
	local content_line
	local main_line
	local done_line
	local main_checksum
	local content_checksum
	local query_args
	if [[ "$name" == "first" ]]; then
		query_args=(--content-definition-script "$CONTENT_SCRIPT")
	else
		# The second run uses the repeatable flag form with the same ordered
		# queries, proving both opt-in syntaxes produce the same marker.
		query_args=(
			--content-definition "materials:copper:copper_ingot"
			--content-definition "props:copper:smelting_furnace"
			--content-definition "rooms:copper:smelter_floor"
			--content-definition "recipes:copper:smelt_copper_ingot"
			--content-definition "buildings:copper:smelter_house"
			--content-definition "tech:copper:copper_smelting"
			--content-definition "materials:copper:absent"
			--content-definition "unknown:copper:smelter_house"
		)
	fi

	mkdir -p "$xdg/data" "$xdg/config" "$xdg/cache"
	SERVER_LOG="$log"
	: >"$log"
	"$ROOT/target/debug/townsmith-server" --listen "$port" --sessions 1 --role mayor \
		--content-packs "$ROOT/content/mods" --live-pack copper:age \
		--save "$save" >"$log" 2>&1 &
	SERVER_PID=$!
	wait_for_log "$log" "$SERVER_PID" "SERVER_LISTEN status=ok address=" 10
	if ! grep -qF "$LIVE_MARKER" "$log"; then
		echo "MP content-definition smoke ($name) failed: live-pack startup marker missing" >&2
		cat "$log" >&2
		exit 1
	fi

	set +e
	output="$(timeout 60s env -u DISPLAY -u WAYLAND_DISPLAY \
		XDG_DATA_HOME="$xdg/data" XDG_CONFIG_HOME="$xdg/config" XDG_CACHE_HOME="$xdg/cache" \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --port "$port" "${query_args[@]}" 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "MP content-definition smoke ($name) failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -q '^MP_WORLD_CLIENT status=fail ' <<<"$output"; then
		echo "MP content-definition smoke ($name) failed: client reported a failure" >&2
		exit 1
	fi

	content_line="$(grep '^MP_CONTENT_DEFINITION status=ok ' <<<"$output" | tail -1 || true)"
	main_line="$(grep '^MP_WORLD_CLIENT status=ok ' <<<"$output" | tail -1 || true)"
	done_line="$(grep '^MP_WORLD_CLIENT_DONE status=ok ' <<<"$output" | tail -1 || true)"
	if [[ -z "$content_line" || -z "$main_line" || -z "$done_line" ]]; then
		echo "MP content-definition smoke ($name) failed: missing content, main, or done marker" >&2
		exit 1
	fi
	if [[ "$(grep -c '^MP_CONTENT_DEFINITION status=ok ' <<<"$output" || true)" -ne 1 ]]; then
		echo "MP content-definition smoke ($name) failed: expected exactly one MP_CONTENT_DEFINITION marker" >&2
		exit 1
	fi
	if [[ ! "$content_line" =~ $CONTENT_CONTRACT ]]; then
		echo "MP content-definition smoke ($name) content marker mismatch: $content_line" >&2
		exit 1
	fi
	if [[ ! "$main_line" =~ $MAIN_CONTRACT ]]; then
		echo "MP content-definition smoke ($name) main marker mismatch: $main_line" >&2
		exit 1
	fi
	if [[ ! "$done_line" =~ $DONE_CONTRACT ]]; then
		echo "MP content-definition smoke ($name) done marker mismatch: $done_line" >&2
		exit 1
	fi

	main_checksum="$(sed -n 's/^MP_WORLD_CLIENT status=ok .* checksum=\([0-9a-f]\{16\}\) road_checksum=.*/\1/p' <<<"$main_line")"
	content_checksum="$(sed -n 's/^MP_CONTENT_DEFINITION status=ok .* checksum=\([0-9a-f]\{16\}\)$/\1/p' <<<"$content_line")"
	if [[ ! "$main_checksum" =~ ^[0-9a-f]{16}$ || ! "$content_checksum" =~ ^[0-9a-f]{16}$ ]]; then
		echo "MP content-definition smoke ($name) failed: missing 16-hex checksums" >&2
		exit 1
	fi

	wait_for_log "$log" "$SERVER_PID" "SERVER_LISTEN status=ok sessions=1 commands=18 " 10
	wait_for_exit "$SERVER_PID" 10
	stop_server
	if ! grep -Eq "SERVER_LISTEN status=ok sessions=1 commands=18 saves=[0-9]+ tick=6 checksum=$main_checksum$" "$log"; then
		echo "MP content-definition smoke ($name) failed: server final tick/checksum or command count mismatch" >&2
		cat "$log" >&2
		exit 1
	fi

	printf '%s\n' "$content_line" >"$prefix.content"
	printf '%s\n' "$content_line" >"$prefix.marker"
	printf '%s\n' "$content_line" >"$prefix.txt"
	printf '%s\n' "$main_line" >>"$prefix.txt"
	printf '%s\n' "$done_line" >>"$prefix.txt"
	printf '%s\n' "$content_checksum" >"$prefix.content_checksum"
	printf '%s\n' "$main_checksum" >"$prefix.world_checksum"
}

# run_failfast NAME EXPECTED_ERROR ARGS...
run_failfast() {
	local name="$1"
	local expected_error="$2"
	shift 2
	local output
	local status
	set +e
	output="$(timeout 30s env -u DISPLAY -u WAYLAND_DISPLAY \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://mp_world_client.tscn -- \
		--smoke --port 1 "$@" 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -eq 0 ]]; then
		echo "MP content-definition fail-fast ($name) failed: unexpectedly exited 0" >&2
		exit 1
	fi
	if ! grep -q "^MP_WORLD_CLIENT status=fail error=${expected_error} " <<<"$output"; then
		echo "MP content-definition fail-fast ($name) failed: expected error=${expected_error}" >&2
		exit 1
	fi
}

FIRST_PORT="$(pick_port "${MP_CONTENT_DEFINITION_PORT:-}")"
SECOND_PORT="$(pick_port "${MP_CONTENT_DEFINITION_SECOND_PORT:-}")"
for _ in 1 2 3 4 5; do
	[[ "$SECOND_PORT" != "$FIRST_PORT" ]] && break
	SECOND_PORT="$(pick_port "")"
done
if [[ "$SECOND_PORT" == "$FIRST_PORT" ]]; then
	echo "MP content-definition smoke failed: both runs selected port $FIRST_PORT" >&2
	exit 1
fi

run_block first "$FIRST_PORT" "$SMOKE_DIR/first"
run_block second "$SECOND_PORT" "$SMOKE_DIR/second"

for marker in content marker content_checksum world_checksum; do
	if ! diff -u "$SMOKE_DIR/first.$marker" "$SMOKE_DIR/second.$marker"; then
		echo "MP content-definition smoke failed: $marker differs between runs" >&2
		exit 1
	fi
done
if ! diff -u "$SMOKE_DIR/first.txt" "$SMOKE_DIR/second.txt"; then
	echo "MP content-definition smoke failed: deterministic marker lines differ between runs" >&2
	exit 1
fi

run_failfast malformed_kind content_definition_kind_invalid \
	--content-definition-script "bad kind:copper:smelter_house"
run_failfast malformed_id content_definition_id_invalid \
	--content-definition-script "buildings:copper"
run_failfast malformed_token content_definition_script_invalid \
	--content-definition-script "buildings"
run_failfast unknown_flag content_definition_unknown_flag \
	--content-definition-bogus
run_failfast duplicate_script content_definition_flag_duplicate \
	--content-definition-script "materials:copper:copper_ingot" \
	--content-definition-script "materials:copper:copper_ingot"
run_failfast duplicate_query content_definition_query_duplicate \
	--content-definition "materials:copper:copper_ingot" \
	--content-definition "materials:copper:copper_ingot"
run_failfast missing_value content_definition_value_missing \
	--content-definition-script

echo "MP_CONTENT_DEFINITION_SMOKE status=ok runs=2 queries=8 found=6 missing=1 bad_kind=1 failfast=7 checksum=$(cat "$SMOKE_DIR/first.content_checksum") tick=6 world_checksum=$(cat "$SMOKE_DIR/first.world_checksum") commands=18"
