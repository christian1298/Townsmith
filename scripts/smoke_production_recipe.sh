#!/usr/bin/env bash
# Headless contract for switching a workshop recipe from the F1 Resources &
# production panel through the authoritative bridge mutation.
#
# Success:
#   PRODUCTION_RECIPE status=ok checks=<n> bridge=1 switch=1 persist=1 refusal=1 readonly=1 focus=1 pad=1 copy=1 export=1 i18n=1 checksum=<16 hex>
#   PRODUCTION_RECIPE_SMOKE OK
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "Building debug GDExtension..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
CONTRACT='^PRODUCTION_RECIPE status=ok checks=[0-9]+ bridge=1 switch=1 persist=1 refusal=1 readonly=1 focus=1 pad=1 copy=1 export=1 i18n=1 checksum=[0-9a-f]{16}$'

run_once() {
	local log="$1" home="$2" output status marker
	mkdir -p "$home/data" "$home/config" "$home/cache"
	set +e
	output="$(XDG_DATA_HOME="$home/data" XDG_CONFIG_HOME="$home/config" XDG_CACHE_HOME="$home/cache" \
		timeout 180s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://production_recipe_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Production recipe smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Production recipe smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'PRODUCTION_RECIPE_SMOKE OK' <<<"$output"; then
		echo "Production recipe smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^PRODUCTION_RECIPE status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Production recipe smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/run1"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/run2"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Production recipe smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Production recipe smoke failed: locale table is not green" >&2
	exit 1
fi
echo "PRODUCTION_RECIPE_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
