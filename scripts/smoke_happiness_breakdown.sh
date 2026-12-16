#!/usr/bin/env bash
# Deterministic contract for the F1 happiness and needs factor breakdown
# (docs/101, docs/100 B-100, docs/57 §5.14, docs/50 §2.1).
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), runs the bridge + panel + world dashboard fixture twice
# headless in an isolated user-data directory, requires the same marker both
# times, and checks the EN/DE locale table.
#
# Success:
#   HAPPINESS_BREAKDOWN status=ok checks=<n> rows=1 reconcile=1 short=1 empty=1 missing=1 readonly=1 pad=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^HAPPINESS_BREAKDOWN status=ok checks=[0-9]+ rows=1 reconcile=1 short=1 empty=1 missing=1 readonly=1 pad=1 i18n=1$'

run_happiness() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$SMOKE_DIR/data" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://happiness_breakdown_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Happiness breakdown smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Happiness breakdown smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^HAPPINESS_BREAKDOWN status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Happiness breakdown smoke failed: no HAPPINESS_BREAKDOWN status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Happiness breakdown smoke contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

run_happiness "$SMOKE_DIR/first.marker"
run_happiness "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Happiness breakdown smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Happiness breakdown smoke failed: locale table is not green" >&2
	exit 1
fi

echo "HAPPINESS_BREAKDOWN_SMOKE OK ${FIRST_MARKER#HAPPINESS_BREAKDOWN }"
