#!/usr/bin/env bash
# Headless contract for the F1 dashboard District budgets readout.
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), runs the bridge/panel fixture scene twice under a temp
# XDG_DATA_HOME, and requires the same marker both times. The static EN/DE
# locale table check runs here too, so the new keys cannot land in one locale.
#
# Success:
#   DISTRICT_BUDGET status=ok checks=<n> rows=1 reconcile=1 funding=1 empty=1 readonly=1 pad=1 i18n=1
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

CONTRACT='^DISTRICT_BUDGET status=ok checks=[0-9]+ rows=1 reconcile=1 funding=1 empty=1 readonly=1 pad=1 i18n=1$'

run_smoke() {
	local log="$1"
	local data_dir
	data_dir="$(mktemp -d "$SMOKE_DIR/data.XXXXXX")"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://district_budget_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "District budget smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "District budget smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^DISTRICT_BUDGET status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "District budget smoke failed: no DISTRICT_BUDGET status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "District budget smoke contract mismatch: $marker" >&2
		exit 1
	fi
	if ! grep -qx 'DISTRICT_BUDGET_SMOKE status=ok' <<<"$output"; then
		echo "District budget smoke failed: no DISTRICT_BUDGET_SMOKE status=ok marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_smoke "$SMOKE_DIR/first.marker"
run_smoke "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "District budget smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "District budget smoke failed: locale table is not green" >&2
	exit 1
fi

echo "DISTRICT_BUDGET_SMOKE OK ${FIRST_MARKER#DISTRICT_BUDGET }"
