#!/usr/bin/env bash
# Headless contract for the time-vote panel Copy / Export TSV actions
# (docs/05 - Multiplayer.md §Time-vote client panel).
#
# Runs `godot/time_vote_export_smoke.tscn` headless twice under isolated temp
# XDG_DATA_HOME dirs and requires identical markers:
#   TIME_VOTE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers the full modeled vote table in fixed field order with localized
# headers/sections/`—` + Missing reasons, TSV quoting for tabs/newlines/CR/
# quotes/backslashes, deterministic output independent of dictionary order,
# headless/injectable clipboard copy, atomic `user://exports/time_vote.tsv`
# export with injectable directory/bounds and absent/empty/oversize/IO
# refusals, click/keyboard/pad activation on the closed Copy/Export pair,
# EN/DE plus pseudo bounds, Reduced-motion instant status, and read-only
# behavior (no vote command, no model mutation).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
CONTRACT='^TIME_VOTE_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	mkdir -p "$data_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://time_vote_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Time-vote export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Time-vote export smoke failed: missing translation key" >&2
		exit 1
	fi
	marker="$(grep '^TIME_VOTE_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Time-vote export smoke contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Time-vote export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Time-vote export smoke failed: locale table is not green" >&2
	exit 1
fi
echo "TIME_VOTE_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
