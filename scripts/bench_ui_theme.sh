#!/usr/bin/env bash
# Design-system Theme build microbenchmark (docs/15).
#
# Runs `godot/ui_theme_bench.tscn` headless under an isolated XDG root and
# requires the soft-budget marker:
#
#   UI_THEME_BENCH dark_us_median=<n> light_us_median=<n> hc_us_median=<n> status=ok
#
# The scene times build(), build_light(), and build_high_contrast() after
# warm-up and fails when a median exceeds its generous per-build ceiling. The
# ceiling is a guard against an order-of-magnitude regression, not the 1M gate.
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

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

BENCH_DIR="$(mktemp -d)"
trap 'rm -rf "$BENCH_DIR"' EXIT
mkdir -p "$BENCH_DIR/data" "$BENCH_DIR/config" "$BENCH_DIR/cache"

set +e
OUTPUT="$(
	XDG_DATA_HOME="$BENCH_DIR/data" \
	XDG_CONFIG_HOME="$BENCH_DIR/config" \
	XDG_CACHE_HOME="$BENCH_DIR/cache" \
	timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://ui_theme_bench.tscn 2>&1
)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT" >&2

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "UI theme benchmark failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^UI_THEME_BENCH ' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "UI theme benchmark failed: no UI_THEME_BENCH marker" >&2
	exit 1
fi
CONTRACT='^UI_THEME_BENCH dark_us_median=[0-9]+ light_us_median=[0-9]+ hc_us_median=[0-9]+ status=ok$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "UI theme benchmark contract mismatch: $LINE" >&2
	exit 1
fi

printf '%s\n' "$LINE"
echo "UI_THEME_BENCH_OK status=ok"
