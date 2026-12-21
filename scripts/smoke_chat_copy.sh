#!/usr/bin/env bash
# Headless contract for the standalone chat panel **Copy transcript** action
# (docs/05 §Chat panel, docs/102).
#
# Runs `godot/chat_copy_smoke.tscn` twice under isolated temp XDG_DATA_HOME
# dirs and requires identical markers:
#
#   CHAT_COPY status=ok checks=<n> copy=1 full=1 ignore=1 empty=1 focus=1 pad=1 i18n=1 readonly=1
#   CHAT_COPY_SMOKE OK CHAT_COPY status=ok ...
#
# Covers exact EN/DE deterministic transcript/value text (sequence, sender,
# body, kind, status, ignored, missing fields), all retained messages
# independent of paging/ignore filtering, focus/Enter/Space/A/Ctrl+C,
# pad/D-pad activation, empty/hidden/injected bounds refusals, bounded
# status/live text and a11y, and unchanged chat state/wire commands.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-/home/chris/.local/bin/godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	if command -v godot >/dev/null 2>&1; then
		GODOT_BIN="godot"
	else
		echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
		exit 2
	fi
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
CONTRACT='^CHAT_COPY status=ok checks=[0-9]+ copy=1 full=1 ignore=1 empty=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://chat_copy_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Chat copy smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$output"; then
		echo "Chat copy smoke failed: script error or parse error in output" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Chat copy smoke failed: missing translation key" >&2
		exit 1
	fi
	marker="$(grep '^CHAT_COPY status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Chat copy smoke contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Chat copy smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
echo "CHAT_COPY_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
