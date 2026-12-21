#!/usr/bin/env bash
# Editor Library popup **Copy hash** contract (docs/98 §22e).
#
# Boots the real editor.tscn twice under isolated XDG_DATA_HOME/library roots
# and requires an identical marker:
#   EDITOR_LIBRARY_COPY_HASH status=ok checks=<n> copy=1 hash=1 empty=1 focus=1 pad=1 i18n=1 readonly=1
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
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
CONTRACT='^EDITOR_LIBRARY_COPY_HASH\ status=ok\ checks=[0-9]+\ copy=1\ hash=1\ empty=1\ focus=1\ pad=1\ i18n=1\ readonly=1$'

run_once() {
	local log="$1" data_dir="$2" library_dir="$3" output status marker
	mkdir -p "$data_dir" "$library_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://editor_library_copy_hash_smoke.tscn -- \
		--library-root "$library_dir" 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Editor library copy hash smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	marker="$(grep '^EDITOR_LIBRARY_COPY_HASH status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Editor library copy hash contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first" "$SMOKE_DIR/library_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second" "$SMOKE_DIR/library_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Editor library copy hash smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
echo "EDITOR_LIBRARY_COPY_HASH_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
