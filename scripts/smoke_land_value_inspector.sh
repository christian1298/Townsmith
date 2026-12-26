#!/usr/bin/env bash
# Headless contract for the read-only land-value cell hover/click inspector
# (docs/57 §5.1, docs/101).
#
# Builds the debug GDExtension when missing, imports once with the clean
# worktree retry, and runs `godot/land_value_inspector_smoke.tscn` twice under
# isolated temp XDG_DATA_HOME directories. Requires:
#   LAND_VALUE_INSPECTOR status=ok checks=<n> hover=1 click=1 pin=1 throttle=1 cache=1 bounds=1 missing=1 a11y=1 rtl=1 photo=1 readonly=1 i18n=1
#
# Covers the pure missing/malformed builder, real F7 heatmap + Shift+V overlay
# pointer hover and direct bridge parity for placement/open-ground cells,
# click pin/unpin/close with focusable controls, Esc/B/pad cancel ordering,
# 0.15 s throttle/coalesce/cache hit/bounded cache, blocking UI/pause/modal/tool
# gating, 200% viewport clamp, theme/photo/Reduced motion, EN/DE/RTL/pseudo
# bounded a11y, unavailable/error/method-missing honesty, and unchanged
# checksums/save bytes. Also runs the EN/DE locale table gate.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^LAND_VALUE_INSPECTOR status=ok checks=[0-9]+ hover=1 click=1 pin=1 throttle=1 cache=1 bounds=1 missing=1 a11y=1 rtl=1 photo=1 readonly=1 i18n=1$'

run_inspector() {
	local data_dir="$1"
	local log="$2"
	local output
	local godot_status
	mkdir -p "$data_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s "$GODOT_BIN" --headless \
		--path "$ROOT/godot" res://land_value_inspector_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Land value inspector smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Land value inspector smoke failed: missing translation key" >&2
		exit 1
	fi
	local marker
	marker="$(grep '^LAND_VALUE_INSPECTOR status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Land value inspector smoke failed: no LAND_VALUE_INSPECTOR status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Land value inspector contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_inspector "$SMOKE_DIR/data1" "$SMOKE_DIR/first.marker"
run_inspector "$SMOKE_DIR/data2" "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Land value inspector smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Land value inspector smoke failed: locale table is not green" >&2
	exit 1
fi

echo "LAND_VALUE_INSPECTOR_SMOKE OK ${FIRST_MARKER#LAND_VALUE_INSPECTOR }"
