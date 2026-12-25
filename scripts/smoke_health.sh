#!/usr/bin/env bash
# Headless contract for sickness and clinic recovery in the HUD.
#
# Boots the real world scene, builds a home and a completed job building,
# attaches a clinic, ticks ten days (low illness), removes the clinic and ticks
# ten days (illness rises, health decays), re-adds it and ticks ten days (health
# recovers), then saves/loads the world and checks the health layer persisted.
# The demand panel is checked in EN and DE. The 10% warning predicate is
# exercised with a synthetic 0.12 sick share because the uncovered illness cap
# is about 6%.
#
# Success:
#   HEALTH status=ok checks=<n> clinic=1 sick=1 recover=1 neutral=1 persist=1 i18n=1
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

CONTRACT='^HEALTH status=ok checks=[0-9]+ clinic=1 sick=1 recover=1 neutral=1 persist=1 i18n=1$'

run_health() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$SMOKE_DIR/data" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://health_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Health smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Health smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^HEALTH status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Health smoke failed: no HEALTH status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Health smoke contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

run_health "$SMOKE_DIR/first.marker"
run_health "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Health smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Health smoke failed: locale table is not green" >&2
	exit 1
fi

echo "HEALTH_SMOKE OK ${FIRST_MARKER#HEALTH }"
