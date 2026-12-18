#!/usr/bin/env bash
# Headless contract for the F1 City events summary section
# (docs/100 B-130, docs/57 §5.14).
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), runs the events summary fixture twice headless in isolated
# user data directories, and requires the same marker both times. The static
# EN/DE world table check runs here too so new keys cannot land in one locale.
#
# Success:
#   EVENTS_SUMMARY status=ok checks=<n> active=1 upcoming=1 order=1 empty=1 countdown=1 pad=1 readonly=1 i18n=1
#   EVENTS_SUMMARY_EFFECTS status=ok checks=<n> attendance=1 revenue=1 happiness=1 days=1 fallback=1 pad=1 i18n=1
#   EVENTS_SUMMARY_SMOKE OK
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

CONTRACT='^EVENTS_SUMMARY status=ok checks=[0-9]+ active=1 upcoming=1 order=1 empty=1 countdown=1 pad=1 readonly=1 i18n=1$'
EFFECTS_CONTRACT='^EVENTS_SUMMARY_EFFECTS status=ok checks=[0-9]+ attendance=1 revenue=1 happiness=1 days=1 fallback=1 pad=1 i18n=1$'

run_summary() {
	local log="$1"
	local effects_log="$2"
	local data_dir="$3"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://events_summary_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Events summary smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Events summary smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^EVENTS_SUMMARY status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Events summary smoke failed: no EVENTS_SUMMARY status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Events summary smoke contract mismatch: $marker" >&2
		exit 1
	fi

	local effects_marker
	effects_marker="$(grep '^EVENTS_SUMMARY_EFFECTS status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$effects_marker" ]]; then
		echo "Events summary smoke failed: no EVENTS_SUMMARY_EFFECTS status marker" >&2
		exit 1
	fi
	if [[ ! "$effects_marker" =~ $EFFECTS_CONTRACT ]]; then
		echo "Events summary effects contract mismatch: $effects_marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
	printf '%s\n' "$effects_marker" >"$effects_log"
}

mkdir -p "$SMOKE_DIR/data_first" "$SMOKE_DIR/data_second"
run_summary "$SMOKE_DIR/first.marker" "$SMOKE_DIR/first.effects" "$SMOKE_DIR/data_first"
run_summary "$SMOKE_DIR/second.marker" "$SMOKE_DIR/second.effects" "$SMOKE_DIR/data_second"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
FIRST_EFFECTS_MARKER="$(cat "$SMOKE_DIR/first.effects")"
SECOND_EFFECTS_MARKER="$(cat "$SMOKE_DIR/second.effects")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Events summary smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi
if [[ "$FIRST_EFFECTS_MARKER" != "$SECOND_EFFECTS_MARKER" ]]; then
	echo "Events summary smoke failed: effect markers differ between runs" >&2
	echo "  first:  $FIRST_EFFECTS_MARKER" >&2
	echo "  second: $SECOND_EFFECTS_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Events summary smoke failed: locale table is not green" >&2
	exit 1
fi

echo "$FIRST_EFFECTS_MARKER"
echo "EVENTS_SUMMARY_SMOKE OK ${FIRST_MARKER#EVENTS_SUMMARY }"
