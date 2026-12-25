#!/usr/bin/env bash
# Headless deterministic smoke for the read-only bridge live-pack catalog.
#
# Drives the real Godot bridge: `content_live_packs_json` lists the committed
# Copper Age and example packs with runtime checksum parity, never activates or
# mutates the held live pack, reports invalid/missing/empty/unsafe roots and
# per-entry manifest errors deterministically, and stays strict JSON. Runs twice
# and requires identical output:
#
#   LIVE_PACK_CATALOG status=ok checks=<n> packs=2 valid=2 invalid=0 parity=1 errors=1 empty=1 readonly=1 deterministic=1
#   LIVE_PACK_CATALOG_SMOKE OK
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

CONTRACT='^LIVE_PACK_CATALOG status=ok checks=[0-9]+ packs=2 valid=2 invalid=0 parity=1 errors=1 empty=1 readonly=1 deterministic=1$'

run_smoke() {
	local log="$1"
	local marker_file="$2"
	local output
	local godot_status
	set +e
	output="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" -s res://live_pack_catalog_smoke.gd 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Live pack catalog smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$output"; then
		echo "Live pack catalog smoke failed: Godot reported a script error" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^LIVE_PACK_CATALOG status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Live pack catalog smoke failed: no LIVE_PACK_CATALOG status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Live pack catalog smoke contract mismatch: $marker" >&2
		exit 1
	fi
	if grep -Eq '^LIVE_PACK_CATALOG status=fail|^LIVE_PACK_CATALOG_FAILURES' <<<"$output"; then
		echo "Live pack catalog smoke failed: a failure marker or check was printed" >&2
		exit 1
	fi
	if ! grep -qE '^LIVE_PACK_CATALOG_SMOKE OK$' <<<"$output"; then
		echo "Live pack catalog smoke failed: missing LIVE_PACK_CATALOG_SMOKE OK" >&2
		exit 1
	fi

	grep '^LIVE_PACK_CATALOG' <<<"$output" >"$log" || true
	printf '%s\n' "$marker" >"$marker_file"
}

run_smoke "$SMOKE_DIR/first.txt" "$SMOKE_DIR/first.marker"
run_smoke "$SMOKE_DIR/second.txt" "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"

if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Live pack catalog smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

if ! diff -u "$SMOKE_DIR/first.txt" "$SMOKE_DIR/second.txt"; then
	echo "Live pack catalog smoke failed: deterministic output differs" >&2
	exit 1
fi

echo "$SECOND_MARKER"
echo "LIVE_PACK_CATALOG_SMOKE OK"
