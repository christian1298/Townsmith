#!/usr/bin/env bash
# Headless deterministic smoke for structured live content definitions.
#
# Drives the real Godot bridge: before load every kind is absent with null
# fields and the batch listing is empty; `load_live_content` resolves the
# committed Copper Age pack; `content_definition_json` returns every authored
# field for materials, props, rooms, recipes, buildings, and tech (with
# source/pack provenance, missing ids and unknown kinds); `content_definitions_json`
# lists all six kinds in canonical order with single-read parity, filters,
# cursor pagination, limit clamps and stable error codes; reads leave the held
# pack untouched; and `clear_live_content` clears the surface. Runs twice and
# requires identical deterministic output:
#
#   CONTENT_DEFINITIONS status=ok checks=<n> kinds=6 fields=1 missing=1 bad_kind=1 empty=1 clear=1 readonly=1 batch=1 filter=1 page=1 bounds=1 deterministic=1
#   CONTENT_DEFINITIONS_SMOKE OK
#
# Set GODOT=/path/to/godot when Godot is not on PATH.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# The project imports its GDExtension. Build only when the library is missing.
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

CONTRACT='^CONTENT_DEFINITIONS status=ok checks=[0-9]+ kinds=6 fields=1 missing=1 bad_kind=1 empty=1 clear=1 readonly=1 batch=1 filter=1 page=1 bounds=1 deterministic=1$'

run_smoke() {
	local log="$1"
	local marker_file="$2"
	local output
	local godot_status
	set +e
	output="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" -s res://content_definitions_smoke.gd 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Content definitions smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$output"; then
		echo "Content definitions smoke failed: Godot reported a script error" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^CONTENT_DEFINITIONS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Content definitions smoke failed: no CONTENT_DEFINITIONS status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Content definitions smoke contract mismatch: $marker" >&2
		exit 1
	fi
	if grep -Eq '^CONTENT_DEFINITIONS status=fail|^CONTENT_DEFINITIONS_FAILURES' <<<"$output"; then
		echo "Content definitions smoke failed: a failure marker or check was printed" >&2
		exit 1
	fi
	if ! grep -qE '^CONTENT_DEFINITIONS_SMOKE OK$' <<<"$output"; then
		echo "Content definitions smoke failed: missing CONTENT_DEFINITIONS_SMOKE OK" >&2
		exit 1
	fi

	grep '^CONTENT_DEFINITIONS' <<<"$output" >"$log" || true
	printf '%s\n' "$marker" >"$marker_file"
}

run_smoke "$SMOKE_DIR/first.txt" "$SMOKE_DIR/first.marker"
run_smoke "$SMOKE_DIR/second.txt" "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"

if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Content definitions smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

if ! diff -u "$SMOKE_DIR/first.txt" "$SMOKE_DIR/second.txt"; then
	echo "Content definitions smoke failed: deterministic output differs" >&2
	exit 1
fi

echo "$SECOND_MARKER"
echo "CONTENT_DEFINITIONS_SMOKE OK"
