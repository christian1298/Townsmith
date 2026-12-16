#!/usr/bin/env bash
# Headless contract for the in-game F1 district policy rate/funding editor.
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, runs `godot/district_policy_ui_smoke.tscn` twice under a temp
# XDG_DATA_HOME, and requires the exact marker plus identical output. Also
# checks the world EN/DE table stays green.
#
# Success:
#   DISTRICT_POLICY_UI status=ok checks=<n> res=1 com=1 ind=1 clamp=1 cancel=1 confirm=1 persist=1 projection=1 pad=1 i18n=1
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

CONTRACT='^DISTRICT_POLICY_UI status=ok checks=[0-9]+ res=1 com=1 ind=1 clamp=1 cancel=1 confirm=1 persist=1 projection=1 pad=1 i18n=1$'

run_smoke() {
	local log="$1"
	local data_dir
	data_dir="$(mktemp -d "$SMOKE_DIR/data.XXXXXX")"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://district_policy_ui_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "District policy UI smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "District policy UI smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^DISTRICT_POLICY_UI status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "District policy UI smoke failed: no DISTRICT_POLICY_UI status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "District policy UI smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_smoke "$SMOKE_DIR/first.marker"
run_smoke "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "District policy UI smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "District policy UI smoke failed: locale table is not green" >&2
	exit 1
fi

echo "DISTRICT_POLICY_UI_SMOKE OK ${FIRST_MARKER#DISTRICT_POLICY_UI }"
