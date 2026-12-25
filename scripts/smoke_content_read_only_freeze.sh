#!/usr/bin/env bash
# Headless deterministic smoke for the Q-129 bridge-wide read-only content
# freeze. Opens a real content-bound save through world_load_content_checked
# with a missing and mismatched pack, drives the full public mutator table,
# and checks reads/previews, save refusal, clear-guard, matching reload, and
# normal base-world mutation. Runs twice and requires identical markers.
#
#   CONTENT_READ_ONLY_FREEZE status=ok checks=<n> mutators=<n> reads=1 save=1 clear=1 mismatch=1 base=1 checksum=<16 hex>
#   CONTENT_READ_ONLY_FREEZE_SMOKE OK
#
# Set GODOT=/path/to/godot when Godot is not on PATH.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "Building debug GDExtension..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^CONTENT_READ_ONLY_FREEZE status=ok checks=[0-9]+ mutators=[0-9]+ reads=1 save=1 clear=1 mismatch=1 base=1 checksum=[0-9a-f]{16}$'

run_smoke() {
	local log="$1"
	local marker_file="$2"
	local output
	local godot_status
	set +e
	output="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" -s res://content_read_only_freeze_smoke.gd 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Content read-only freeze smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$output"; then
		echo "Content read-only freeze smoke failed: Godot reported a script error" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^CONTENT_READ_ONLY_FREEZE status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Content read-only freeze smoke failed: no CONTENT_READ_ONLY_FREEZE status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Content read-only freeze smoke contract mismatch: $marker" >&2
		exit 1
	fi
	if ! grep -qE '^CONTENT_READ_ONLY_FREEZE_SMOKE OK$' <<<"$output"; then
		echo "Content read-only freeze smoke failed: missing CONTENT_READ_ONLY_FREEZE_SMOKE OK" >&2
		exit 1
	fi

	grep '^CONTENT_READ_ONLY_FREEZE' <<<"$output" >"$log" || true
	printf '%s\n' "$marker" >"$marker_file"
}

run_smoke "$SMOKE_DIR/first.txt" "$SMOKE_DIR/first.marker"
run_smoke "$SMOKE_DIR/second.txt" "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"

if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Content read-only freeze smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

if ! diff -u "$SMOKE_DIR/first.txt" "$SMOKE_DIR/second.txt"; then
	echo "Content read-only freeze smoke failed: deterministic output differs" >&2
	exit 1
fi

echo "$SECOND_MARKER"
echo "CONTENT_READ_ONLY_FREEZE_SMOKE OK"
