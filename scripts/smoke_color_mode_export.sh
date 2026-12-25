#!/usr/bin/env bash
# Color mode Copy / Export TSV smoke (docs/102).
#
# Runs `godot/color_mode_export_smoke.gd` headless twice in private user
# directories, asserts the deterministic `COLOR_MODE_EXPORT` marker, and
# re-runs the EN/DE locale table gate.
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

# Godot 4.7 can abort the first headless import in a clean worktree.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^COLOR_MODE_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 order=1 escape=1 missing=1 bounds=1 i18n=1 readonly=1$'

run_smoke() {
	local log="$1"
	local home
	home="$(mktemp -d "$SMOKE_DIR/home.XXXXXX")"
	local output status
	set +e
	output="$(XDG_DATA_HOME="$home" timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		-s res://color_mode_export_smoke.gd 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Color mode export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.' <<<"$output"; then
		echo "Color mode export smoke failed: missing translation key" >&2
		exit 1
	fi
	if grep -Fq 'COLOR_MODE_EXPORT_FAIL' <<<"$output"; then
		echo "Color mode export smoke failed: marker reported failures" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^COLOR_MODE_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Color mode export smoke failed: no COLOR_MODE_EXPORT status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Color mode export smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_smoke "$SMOKE_DIR/first.marker"
run_smoke "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Color mode export smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Color mode export smoke failed: locale table is not green" >&2
	exit 1
fi

printf '%s\n' "$FIRST_MARKER"
echo "COLOR_MODE_EXPORT_SMOKE OK"
