#!/usr/bin/env bash
# Headless contract for the time-vote panel Copy status action
# (docs/05 - Multiplayer.md §Time-vote client panel).
#
# Runs `godot/time_vote_copy_smoke.tscn` headless twice under isolated temp
# XDG_DATA_HOME dirs and requires identical markers:
#   TIME_VOTE_COPY status=ok checks=<n> copy=1 full=1 empty=1 focus=1 pad=1 i18n=1 readonly=1
#   TIME_VOTE_COPY_SMOKE OK ...
#
# Covers deterministic localized TSV summary over state/action/time/initiator/
# yes/no/online/window/cooldown/paused/permissions/error, absent fields `—`,
# empty/absent and clipboard-error refusals, headless/injectable clipboard
# seam, click/focused Enter/Space/A/Ctrl+C and D-pad/A activation, EN/DE and
# pseudo bounds, and read-only/no-wire-command behavior.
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

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
CONTRACT='^TIME_VOTE_COPY status=ok checks=[0-9]+ copy=1 full=1 empty=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	mkdir -p "$data_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://time_vote_copy_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Time-vote copy smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Time-vote copy smoke failed: missing translation key" >&2
		exit 1
	fi
	marker="$(grep '^TIME_VOTE_COPY status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Time-vote copy smoke contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Time-vote copy smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Time-vote copy smoke failed: locale table is not green" >&2
	exit 1
fi
echo "TIME_VOTE_COPY_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
