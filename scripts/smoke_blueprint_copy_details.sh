#!/usr/bin/env bash
# Read-only blueprint browser **Copy details** contract (docs/98 §17).
#
# Runs `godot/blueprint_copy_details_smoke.tscn` headless twice under isolated
# temp XDG_DATA_HOME dirs and requires an identical marker:
#   BLUEPRINT_COPY_DETAILS status=ok checks=<n> copy=1 details=1 deps=1 blockers=1 ready=1 empty=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers the exact localized multi-line summary (name, id, full hash, byte
# size, footprint, bounds, preview state, present/missing dependency markers
# with pack prefixes, activation readiness/blockers/definitions-added), absent
# explicit `—`/none values, headless clipboard record + status/live message,
# click/focused Enter/Space/A, Ctrl+Shift+C and existing Y/Ctrl+C hash copy,
# filter focus rules, D-pad focus/accept, EN/DE + pseudo a11y bounds, RTL
# mirroring, and unchanged library/thumbnail checksums.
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
CONTRACT='^BLUEPRINT_COPY_DETAILS\ status=ok\ checks=[0-9]+\ copy=1\ details=1\ deps=1\ blockers=1\ ready=1\ empty=1\ focus=1\ pad=1\ i18n=1\ readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://blueprint_copy_details_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Blueprint copy details smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	marker="$(grep '^BLUEPRINT_COPY_DETAILS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Blueprint copy details contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Blueprint copy details smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
echo "BLUEPRINT_COPY_DETAILS_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
