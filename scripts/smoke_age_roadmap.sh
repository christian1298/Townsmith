#!/usr/bin/env bash
# Headless contract for the F1 Age roadmap dashboard section (docs/100 B-120,
# docs/101).
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), runs the section fixture scene twice headless in isolated
# user data directories, and requires the same marker both times. The static
# EN/DE world table check runs here too, so the new keys cannot land in only one
# locale.
#
# Success:
#   AGE_ROADMAP status=ok checks=<n> rows=5 current=1 next=1 locked=1 empty=1 readonly=1 pad=1 i18n=1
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

CONTRACT='^AGE_ROADMAP status=ok checks=[0-9]+ rows=5 current=1 next=1 locked=1 empty=1 readonly=1 pad=1 i18n=1$'

run_roadmap() {
	local log="$1"
	local data_dir="$2"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://age_roadmap_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Age roadmap smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Age roadmap smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^AGE_ROADMAP status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Age roadmap smoke failed: no AGE_ROADMAP status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Age roadmap smoke contract mismatch: $marker" >&2
		exit 1
	fi

	printf '%s\n' "$marker" >"$log"
}

mkdir -p "$SMOKE_DIR/data_first" "$SMOKE_DIR/data_second"
run_roadmap "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_roadmap "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Age roadmap smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Age roadmap smoke failed: locale table is not green" >&2
	exit 1
fi

echo "AGE_ROADMAP_SMOKE OK ${FIRST_MARKER#AGE_ROADMAP }"
