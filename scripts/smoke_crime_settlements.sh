#!/usr/bin/env bash
# Headless contract for the read-only per-settlement crime/police breakdown
# and settlement-screen rows.
#
# Builds the debug GDExtension, imports once with the clean-worktree retry, and
# runs `crime_settlements_smoke.tscn` twice under a temp XDG_DATA_HOME. Each run
# boots the real world scene with two populated settlements, one empty
# settlement, and one police station; checks the bridge rows (coverage,
# population served, crime/safety), empty/zero fallbacks, pad focus, EN/DE
# parity, and unchanged checksums/save bytes; and requires identical markers.
# Success:
#   CRIME_SETTLEMENTS status=ok checks=<n> coverage=1 crime=1 empty=1 pad=1 readonly=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
CONTRACT='^CRIME_SETTLEMENTS status=ok checks=[0-9]+ coverage=1 crime=1 empty=1 pad=1 readonly=1 i18n=1$'

run_smoke() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$SMOKE_DIR/data" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://crime_settlements_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $godot_status -ne 0 ]]; then
		echo "Crime settlements smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Crime settlements smoke failed: missing translation key" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^CRIME_SETTLEMENTS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Crime settlements smoke failed: no CRIME_SETTLEMENTS status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Crime settlements smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_smoke "$SMOKE_DIR/first.marker"
run_smoke "$SMOKE_DIR/second.marker"
FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Crime settlements smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi
echo "CRIME_SETTLEMENTS_SMOKE OK ${FIRST_MARKER#CRIME_SETTLEMENTS }"
