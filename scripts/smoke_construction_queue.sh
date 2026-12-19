#!/usr/bin/env bash
# Headless contract for the F1 dashboard Construction queue section
# (docs/57 §5.14, docs/100 B-136, docs/101).
#
# Builds the debug GDExtension, imports once (with the usual single retry for
# a clean worktree), runs the real-world queue fixture twice under isolated
# XDG_DATA_HOME directories, requires the exact markers and identical output,
# and checks the EN/DE world table so the new section keys cannot land in only
# one locale.
#
# Success:
#   CONSTRUCTION_QUEUE status=ok checks=<n> rows=1 order=1 stalled=1 cap=1 jump=1 empty=1 photo=1 pad=1 readonly=1 i18n=1
#   CONSTRUCTION_ETA status=ok checks=<n> active=1 stalled=1 unknown=1 duration=1 i18n=1 readonly=1
#   CONSTRUCTION_FILTER status=ok checks=<n> all=1 active=1 stalled=1 empty=1 count=1 focus=1 pad=1 i18n=1 readonly=1
#   CONSTRUCTION_FILTER_SMOKE OK
#   CONSTRUCTION_QUEUE_SMOKE OK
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

CONTRACT='^CONSTRUCTION_QUEUE status=ok checks=[0-9]+ rows=1 order=1 stalled=1 cap=1 jump=1 empty=1 photo=1 pad=1 readonly=1 i18n=1$'
ETA_CONTRACT='^CONSTRUCTION_ETA status=ok checks=[0-9]+ active=1 stalled=1 unknown=1 duration=1 i18n=1 readonly=1$'
FILTER_CONTRACT='^CONSTRUCTION_FILTER status=ok checks=[0-9]+ all=1 active=1 stalled=1 empty=1 count=1 focus=1 pad=1 i18n=1 readonly=1$'

run_queue() {
	local log="$1"
	local data_dir
	data_dir="$(mktemp -d "$SMOKE_DIR/data.XXXXXX")"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://construction_queue_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Construction queue smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Construction queue smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fxq 'CONSTRUCTION_QUEUE_SMOKE OK' <<<"$output"; then
		echo "Construction queue smoke failed: missing CONSTRUCTION_QUEUE_SMOKE OK" >&2
		exit 1
	fi
	if ! grep -Fxq 'CONSTRUCTION_FILTER_SMOKE OK' <<<"$output"; then
		echo "Construction queue smoke failed: missing CONSTRUCTION_FILTER_SMOKE OK" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^CONSTRUCTION_QUEUE status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Construction queue smoke failed: no CONSTRUCTION_QUEUE status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Construction queue smoke contract mismatch: $marker" >&2
		exit 1
	fi
	local eta_marker
	eta_marker="$(grep '^CONSTRUCTION_ETA status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$eta_marker" ]]; then
		echo "Construction queue smoke failed: no CONSTRUCTION_ETA status marker" >&2
		exit 1
	fi
	if [[ ! "$eta_marker" =~ $ETA_CONTRACT ]]; then
		echo "Construction queue smoke ETA contract mismatch: $eta_marker" >&2
		exit 1
	fi
	local filter_marker
	filter_marker="$(grep '^CONSTRUCTION_FILTER status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$filter_marker" ]]; then
		echo "Construction queue smoke failed: no CONSTRUCTION_FILTER status marker" >&2
		exit 1
	fi
	if [[ ! "$filter_marker" =~ $FILTER_CONTRACT ]]; then
		echo "Construction queue smoke filter contract mismatch: $filter_marker" >&2
		exit 1
	fi
	printf '%s\n%s\n%s\n' "$marker" "$eta_marker" "$filter_marker" >"$log"
}

run_queue "$SMOKE_DIR/first.marker"
run_queue "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(sed -n '1p' "$SMOKE_DIR/first.marker")"
FIRST_ETA="$(sed -n '2p' "$SMOKE_DIR/first.marker")"
FIRST_FILTER="$(sed -n '3p' "$SMOKE_DIR/first.marker")"
if [[ "$(cat "$SMOKE_DIR/first.marker")" != "$(cat "$SMOKE_DIR/second.marker")" ]]; then
	echo "Construction queue smoke failed: markers differ between runs" >&2
	echo "  first:" >&2
	sed 's/^/    /' "$SMOKE_DIR/first.marker" >&2
	echo "  second:" >&2
	sed 's/^/    /' "$SMOKE_DIR/second.marker" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Construction queue smoke failed: locale table is not green" >&2
	exit 1
fi

echo "CONSTRUCTION_QUEUE_SMOKE OK ${FIRST_MARKER#CONSTRUCTION_QUEUE }"
echo "CONSTRUCTION_ETA ${FIRST_ETA#CONSTRUCTION_ETA }"
echo "CONSTRUCTION_FILTER ${FIRST_FILTER#CONSTRUCTION_FILTER }"
