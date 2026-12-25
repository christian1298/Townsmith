#!/usr/bin/env bash
# Dependency-activation contract for the standalone blueprint browser (docs/98 §17).
#
# Runs `godot/blueprint_browser.tscn --dependency-smoke` headless twice under
# isolated temp XDG_DATA_HOME dirs and requires an identical marker:
#   BLUEPRINT_DEPS status=ok checks=<n> resolved=1 order=1 missing=1 cycle=1 idempotent=1 duplicate=1 cancel=1 pad=1 a11y=1 i18n=1 readonly=1
#
# Covers deterministic dependency-first order with a stable id tie-break,
# already-satisfied ids, missing/cycle/duplicate refusals with no dialog and no
# write, cancel, keyboard and D-pad activation, Reduced-motion instant reveal,
# bounded EN/DE a11y text, and an unchanged library checksum.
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
CONTRACT='^BLUEPRINT_DEPS\ status=ok\ checks=[0-9]+\ resolved=1\ order=1\ missing=1\ cycle=1\ idempotent=1\ duplicate=1\ cancel=1\ pad=1\ a11y=1\ i18n=1\ readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://blueprint_browser.tscn -- --dependency-smoke 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Blueprint dependency smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	marker="$(grep '^BLUEPRINT_DEPS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Blueprint dependency contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Blueprint dependency smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
echo "BLUEPRINT_DEPS_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
