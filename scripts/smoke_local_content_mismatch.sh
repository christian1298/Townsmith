#!/usr/bin/env bash
# Headless contract for the read-only local-save content-mismatch panel
# (D-035 / Q-129 follow-up). No display, server, socket, bridge call, save file,
# or profile is touched. Runs the real component twice and requires identical
# deterministic output:
#
#   LOCAL_CONTENT_MISMATCH status=ok checks=<n> missing=1 mismatch=1 malformed=1 valid=1 a11y=1 input=1 checksum=<8 hex>
#   LOCAL_CONTENT_MISMATCH_SMOKE OK
#
# Set GODOT=/path/to/godot when Godot is not on PATH.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# Pure GDScript component; the project still imports its GDExtension. Build
# only when the library is not already present (same convention as
# smoke_content_mismatch.sh).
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

CONTRACT='^LOCAL_CONTENT_MISMATCH status=ok checks=[0-9]+ missing=1 mismatch=1 malformed=1 valid=1 a11y=1 input=1 checksum=[0-9a-f]{8}$'

run_smoke() {
	local log="$1"
	local marker_file="$2"
	local output
	local godot_status
	set +e
	output="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://local_content_mismatch_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Local content mismatch smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$output"; then
		echo "Local content mismatch smoke failed: Godot reported a script error" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^LOCAL_CONTENT_MISMATCH status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Local content mismatch smoke failed: no LOCAL_CONTENT_MISMATCH status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Local content mismatch smoke contract mismatch: $marker" >&2
		exit 1
	fi
	if grep -Eq '^LOCAL_CONTENT_MISMATCH status=fail|^LOCAL_CONTENT_MISMATCH_FAIL' <<<"$output"; then
		echo "Local content mismatch smoke failed: a failure marker or check was printed" >&2
		exit 1
	fi

	grep '^LOCAL_CONTENT_MISMATCH' <<<"$output" >"$log" || true
	printf '%s\n' "$marker" >"$marker_file"
}

run_smoke "$SMOKE_DIR/first.txt" "$SMOKE_DIR/first.marker"
run_smoke "$SMOKE_DIR/second.txt" "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"

if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Local content mismatch smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

if ! diff -u "$SMOKE_DIR/first.txt" "$SMOKE_DIR/second.txt"; then
	echo "Local content mismatch smoke failed: deterministic output differs" >&2
	exit 1
fi

echo "$SECOND_MARKER"
echo "LOCAL_CONTENT_MISMATCH_SMOKE OK"
