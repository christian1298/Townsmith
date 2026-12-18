#!/usr/bin/env bash
# Headless contract for user-saved named district policy presets (docs/100 B-124).
#
# Runs `godot/policy_presets_save_smoke.tscn` twice with isolated XDG_DATA_HOME
# directories and the dedicated `--profile policy_presets_save_smoke` profile,
# so the developer's real/default profile and world saves are never touched.
# Requires the exact marker both times, no missing translation key, and the
# green EN/DE world table.
#
# Success:
#   POLICY_PRESETS_SAVE status=ok checks=<n> save=1 apply=1 delete=1 cancel=1 cap=1 invalid=1 persist=1 pad=1 pending=1 readonly=1 i18n=1
#   POLICY_PRESETS_SAVE_SMOKE OK
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^POLICY_PRESETS_SAVE status=ok checks=[0-9]+ save=1 apply=1 delete=1 cancel=1 cap=1 invalid=1 persist=1 pad=1 pending=1 readonly=1 i18n=1$'

run_smoke() {
	local log="$1"
	local data_dir
	data_dir="$(mktemp -d "$SMOKE_DIR/data.XXXXXX")"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 120s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://policy_presets_save_smoke.tscn -- --profile policy_presets_save_smoke 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Policy presets save smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Policy presets save smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^POLICY_PRESETS_SAVE status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Policy presets save smoke failed: no POLICY_PRESETS_SAVE style marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Policy presets save smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_smoke "$SMOKE_DIR/first.marker"
run_smoke "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Policy presets save smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Policy presets save smoke failed: locale table is not green" >&2
	exit 1
fi

echo "POLICY_PRESETS_SAVE_SMOKE OK ${FIRST_MARKER#POLICY_PRESETS_SAVE }"
