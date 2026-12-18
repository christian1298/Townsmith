#!/usr/bin/env bash
# Deterministic city age transition announcement contract (docs/100 B-121,
# docs/101, docs/59, docs/102).
#
# Builds the debug GDExtension, imports once (with the usual clean-worktree
# retry), runs the real-world age-transition fixture twice headless under an
# isolated user dir, and requires the same marker both times. Also checks the
# EN/DE world table so the new strings cannot land in only one locale.
#
# Success:
#   AGE_TRANSITION status=ok checks=<n> edge=1 baseline=1 once=1 jump=1 pref=1 history=1 readonly=1 i18n=1
#   AGE_TRANSITION_SMOKE OK
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^AGE_TRANSITION status=ok checks=[0-9]+ edge=1 baseline=1 once=1 jump=1 pref=1 history=1 readonly=1 i18n=1$'

run_smoke() {
	local label="$1"
	local xdg="$SMOKE_DIR/$label"
	mkdir -p "$xdg"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$xdg" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://age_transition_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" | tail -60 >&2
	if [[ $godot_status -ne 0 ]]; then
		echo "Age transition smoke failed ($label): Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Age transition smoke failed ($label): missing translation key" >&2
		exit 1
	fi
	local line
	line="$(grep '^AGE_TRANSITION status=' <<<"$output" | tail -1 || true)"
	if [[ ! "$line" =~ $CONTRACT ]]; then
		echo "Age transition contract mismatch ($label): ${line:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$line" >"$SMOKE_DIR/$label.marker"
}

run_smoke first
run_smoke second

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Age transition smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Age transition smoke failed: locale table is not green" >&2
	exit 1
fi
if ! grep -Eq 'PSEUDO_LOCALE .*status=ok' <<<"$("$ROOT/scripts/smoke_pseudo_guard.sh")"; then
	echo "Age transition smoke failed: pseudo-locale guard is not green" >&2
	exit 1
fi

echo "$FIRST_MARKER"
echo "AGE_TRANSITION_SMOKE OK"
