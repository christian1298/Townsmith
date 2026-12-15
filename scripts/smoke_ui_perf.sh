#!/usr/bin/env bash
# Per-second UI refresh throttling and overlay determinism guard
# (docs/100 B-64, docs/101, docs/102).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/ui_perf_smoke.tscn` headless under a temp
# XDG_DATA_HOME. It requires:
#   UI_PERF status=ok checks=<n> closed=1 throttle=1 stable=1 render=1 pad=1 i18n=1
#
# Covers closed-panel events refresh throttling, open-panel ≤1 Hz refresh,
# unchanged world/placement/road/construction/economy/population checksums,
# overlay off-state determinism, render checksum stability, optional
# achievements/land-value counters, pad menu relay, and EN/DE labels.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://ui_perf_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "UI perf smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^UI_PERF status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^UI_PERF\ status=ok\ checks=[0-9]+\ closed=1\ throttle=1\ stable=1\ render=1\ pad=1\ i18n=1$ ]]; then
	echo "UI perf smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "UI_PERF_SMOKE OK"
