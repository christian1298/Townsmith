#!/usr/bin/env bash
# m0-smoke
# Headless smoke for the front-end shell (docs/86).
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), then runs the project's default scene with `--menu-smoke`
# twice. Both runs must print the same deterministic marker:
#
#   MAIN_MENU status=ok buttons=8 focus=new_city checks=18 checksum=<8 hex> continue=1 disabled=1 newest=1 corrupt=1
#
# It then starts the project with the existing `--smoke` user arg and requires
# the terrain marker. That proves `main_menu.gd` still forwards the old scene
# smokes to `main.tscn` now that the menu is the `run/main_scene`. The full
# `scripts/smoke_godot.sh` remains the terrain contract gate; this script only
# proves the hand-over, so it can run on every UI change without duplicating
# that contract. No display or human input is required.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..." >&2
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

MENU_CONTRACT='^MAIN_MENU status=ok buttons=8 focus=new_city checks=[0-9]+ checksum=[0-9a-f]{8} continue=1 disabled=1 newest=1 corrupt=1$'
## Pinned no-save menu shape (Continue + the seven base actions, English).
MENU_CHECKSUM="2cf1465e"
SETTINGS_CONTRACT='^MAIN_MENU_SETTINGS status=ok volume=[0-9]+ muted=(true|false) checks=[0-9]+$'
A11Y_CONTRACT='^MAIN_MENU_A11Y status=ok checks=[0-9]+$'
RESUME_CONTRACT='^MAIN_MENU_RESUME status=ok present=(true|false) save_present=(true|false) resume=first buttons=8->8$'
SAVE_CONTRACT='^MAIN_MENU_SAVE status=ok present=true corrupt=(true|false) resume=(true|false)$'

# Run the menu smoke once and echo its markers on stdout. Diagnostics go to
# stderr so the caller can compare the markers as plain strings.
run_menu() {
	local label="$1"
	local output godot_status marker settings a11y

	set +e
	output="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" -- --menu-smoke 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Main menu smoke failed ($label): Godot exited with status $godot_status" >&2
		exit 1
	fi

	marker="$(grep '^MAIN_MENU status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Main menu smoke failed ($label): no MAIN_MENU status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $MENU_CONTRACT ]]; then
		echo "Main menu smoke contract mismatch ($label): $marker" >&2
		exit 1
	fi
	local menu_checksum
	menu_checksum="$(sed -n 's/.*checksum=\([0-9a-f]\{8\}\).*/\1/p' <<<"$marker")"
	if [[ "$menu_checksum" != "$MENU_CHECKSUM" ]]; then
		echo "Main menu checksum mismatch ($label): $menu_checksum (expected $MENU_CHECKSUM)" >&2
		exit 1
	fi
	if grep -q '^MAIN_MENU status=failed' <<<"$output"; then
		echo "Main menu smoke failed ($label): a failed marker was printed" >&2
		exit 1
	fi
	settings="$(grep '^MAIN_MENU_SETTINGS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$settings" ]]; then
		echo "Main menu smoke failed ($label): no MAIN_MENU_SETTINGS marker" >&2
		exit 1
	fi
	if [[ ! "$settings" =~ $SETTINGS_CONTRACT ]]; then
		echo "Main menu settings contract mismatch ($label): $settings" >&2
		exit 1
	fi
	a11y="$(grep '^MAIN_MENU_A11Y status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$a11y" ]]; then
		echo "Main menu smoke failed ($label): no MAIN_MENU_A11Y marker" >&2
		exit 1
	fi
	if [[ ! "$a11y" =~ $A11Y_CONTRACT ]]; then
		echo "Main menu accessibility contract mismatch ($label): $a11y" >&2
		exit 1
	fi
	resume="$(grep '^MAIN_MENU_RESUME status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$resume" ]]; then
		echo "Main menu smoke failed ($label): no MAIN_MENU_RESUME marker" >&2
		exit 1
	fi
	if [[ ! "$resume" =~ $RESUME_CONTRACT ]]; then
		echo "Main menu resume contract mismatch ($label): $resume" >&2
		exit 1
	fi
	local save_lines save_count
	save_lines="$(grep '^MAIN_MENU_SAVE status=' <<<"$output" || true)"
	save_count="$(grep -c '^MAIN_MENU_SAVE status=' <<<"$output" || true)"
	if [[ "$save_count" -ne 2 ]]; then
		echo "Main menu smoke failed ($label): expected two MAIN_MENU_SAVE markers, got $save_count" >&2
		exit 1
	fi
	while IFS= read -r line; do
		if [[ ! "$line" =~ $SAVE_CONTRACT ]]; then
			echo "Main menu save contract mismatch ($label): $line" >&2
			exit 1
		fi
	done <<<"$save_lines"
	printf '%s\n%s\n%s\n%s\n%s\n' "$marker" "$settings" "$a11y" "$resume" "$save_lines"
}

FIRST_ALL="$(run_menu first)"
FIRST="$(sed -n '1p' <<<"$FIRST_ALL")"
FIRST_SETTINGS="$(sed -n '2p' <<<"$FIRST_ALL")"
FIRST_A11Y="$(sed -n '3p' <<<"$FIRST_ALL")"
FIRST_RESUME="$(sed -n '4p' <<<"$FIRST_ALL")"
FIRST_SAVE="$(sed -n '5,6p' <<<"$FIRST_ALL")"
SECOND_ALL="$(run_menu second)"
SECOND="$(sed -n '1p' <<<"$SECOND_ALL")"
SECOND_SETTINGS="$(sed -n '2p' <<<"$SECOND_ALL")"
SECOND_A11Y="$(sed -n '3p' <<<"$SECOND_ALL")"
SECOND_RESUME="$(sed -n '4p' <<<"$SECOND_ALL")"
SECOND_SAVE="$(sed -n '5,6p' <<<"$SECOND_ALL")"

if [[ "$FIRST" != "$SECOND" ]]; then
	echo "Main menu smoke is not deterministic:" >&2
	echo "  first:  $FIRST" >&2
	echo "  second: $SECOND" >&2
	exit 1
fi
if [[ "$FIRST_RESUME" != "$SECOND_RESUME" ]]; then
	echo "Main menu resume state is not deterministic:" >&2
	echo "  first:  $FIRST_RESUME" >&2
	echo "  second: $SECOND_RESUME" >&2
	exit 1
fi
if [[ "$FIRST_SAVE" != "$SECOND_SAVE" ]]; then
	echo "Main menu save state is not deterministic:" >&2
	echo "  first:  $FIRST_SAVE" >&2
	echo "  second: $SECOND_SAVE" >&2
	exit 1
fi
if [[ "$FIRST_SETTINGS" != "$SECOND_SETTINGS" ]]; then
	echo "Main menu settings are not deterministic:" >&2
	echo "  first:  $FIRST_SETTINGS" >&2
	echo "  second: $SECOND_SETTINGS" >&2
	exit 1
fi
echo "MAIN_MENU_SAVE_SMOKE runs=2 ok"
echo "MAIN_MENU_RESUME_SMOKE runs=2 ${FIRST_RESUME#MAIN_MENU_RESUME }"
echo "MAIN_MENU_SETTINGS_SMOKE runs=2 ${FIRST_SETTINGS#MAIN_MENU_SETTINGS }"
echo "MAIN_MENU_SMOKE runs=2 ${FIRST#MAIN_MENU }"

# Forwarding: the old `-- --smoke` entry point must still reach main.tscn.
set +e
FORWARD_OUTPUT="$(timeout 90s "$GODOT_BIN" --headless --path "$ROOT/godot" -- --smoke 2>&1)"
FORWARD_STATUS=$?
set -e
printf '%s\n' "$FORWARD_OUTPUT" >&2

if [[ $FORWARD_STATUS -ne 0 ]]; then
	echo "Forward smoke failed: Godot exited with status $FORWARD_STATUS" >&2
	exit 1
fi
FORWARD_LINE="$(grep '^SMOKE chunks=' <<<"$FORWARD_OUTPUT" | tail -1 || true)"
if [[ -z "$FORWARD_LINE" ]]; then
	echo "Forward smoke failed: no SMOKE marker, --smoke did not reach main.tscn" >&2
	exit 1
fi
FORWARD_CHUNKS="$(sed -n 's/.*chunks=\([0-9][0-9]*\).*/\1/p' <<<"$FORWARD_LINE")"
FORWARD_STATE="$(sed -n 's/.*status=\([^ ]*\).*/\1/p' <<<"$FORWARD_LINE")"
if [[ "$FORWARD_STATE" != "ok" || -z "$FORWARD_CHUNKS" || "$FORWARD_CHUNKS" -lt 9 ]]; then
	echo "Forward smoke contract mismatch: $FORWARD_LINE" >&2
	exit 1
fi
echo "MAIN_MENU_FORWARD --smoke chunks=$FORWARD_CHUNKS status=ok"
