#!/usr/bin/env bash
# Placement preview Copy / Export TSV contract (docs/100 B-115, docs/101).
#
# Imports once with the clean-worktree retry and runs
# `godot/placement_stats_export_smoke.tscn` headless twice under isolated temp
# XDG_DATA_HOME dirs. Both runs must print the same marker:
#   PLACEMENT_STATS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers the full modeled stat table in fixed row order, localized EN/DE
# headers/labels, `—` + Missing reasons, backslash/tab/CR/LF escaping,
# deterministic output independent of dictionary order/focus/visibility,
# injectable clipboard copy with honest headless reporting, atomic
# `user://exports/placement_stats.tsv` export with injectable directory and
# row/byte caps, absent/empty/hidden/oversize/IO refusals that preserve the
# final file, keyboard/pad activation, bounded pseudo a11y/status strings, and
# no state/row/refresh mutation.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
CONTRACT='^PLACEMENT_STATS_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 order=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	mkdir -p "$data_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://placement_stats_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Placement stats export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Placement stats export smoke failed: missing translation key" >&2
		exit 1
	fi
	marker="$(grep '^PLACEMENT_STATS_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Placement stats export contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Placement stats export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
echo "PLACEMENT_STATS_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
