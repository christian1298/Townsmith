#!/usr/bin/env bash
# Headless population milestone reward and dashboard progress contract
# (docs/57, docs/100 B-24/B-89, docs/101).
#
# Injects synthetic milestone states through the real world refresh path to
# prove the once-only toast, the silent empty/unclaimed cases, EN/DE copy, and
# the read-only F1 "Next milestone" progress row without growing a live
# population. Runs twice and requires identical markers.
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

run_smoke() {
	local label="$1"
	local xdg="$SMOKE_DIR/$label"
	mkdir -p "$xdg"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$xdg" timeout 120s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://world_placement.tscn \
		-- --milestones-smoke 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" | tail -40 >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Milestones smoke failed ($label): Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Milestones smoke failed ($label): missing translation key" >&2
		exit 1
	fi

	local line
	line="$(grep '^MILESTONES ' <<<"$output" | tail -1 || true)"
	if [[ ! "$line" =~ ^MILESTONES\ status=ok\ checks=[0-9]+\ once=1\ empty=1\ toast=1\ i18n=1$ ]]; then
		echo "Milestones contract mismatch ($label): ${line:-no marker}" >&2
		exit 1
	fi
	local progress
	progress="$(grep '^MILESTONE_PROGRESS ' <<<"$output" | tail -1 || true)"
	if [[ ! "$progress" =~ ^MILESTONE_PROGRESS\ status=ok\ checks=[0-9]+\ next=1\ ready=1\ complete=1\ empty=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
		echo "Milestone progress contract mismatch ($label): ${progress:-no marker}" >&2
		exit 1
	fi
	printf '%s\n%s\n' "$line" "$progress" >"$SMOKE_DIR/$label.markers"
}

run_smoke first
run_smoke second

if ! cmp -s "$SMOKE_DIR/first.markers" "$SMOKE_DIR/second.markers"; then
	echo "Milestones smoke failed: markers differ between runs" >&2
	diff -u "$SMOKE_DIR/first.markers" "$SMOKE_DIR/second.markers" >&2 || true
	exit 1
fi

LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Milestones smoke failed: locale table is not green" >&2
	exit 1
fi

echo "MILESTONES_SMOKE status=ok"
echo "MILESTONE_PROGRESS_SMOKE status=ok"
