#!/usr/bin/env bash
# Headless smoke for the read-only building condition wear overlay.
#
# Builds the debug GDExtension only when the library is missing, imports once
# with the usual retry for a clean worktree, and runs
# `godot/condition_visuals_smoke.tscn` headless. It requires the stable line:
#   CONDITION_VISUALS status=ok checks=<n> pristine=1 worn=1 damaged=1 repair=1 reload=1 readonly=1 budget=1
# covering pristine (no overlay pool/draw), worn, damaged, real repair, reload,
# unchanged checksums, and deterministic distance/budget culling.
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

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" res://condition_visuals_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Condition visuals smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^CONDITION_VISUALS status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Condition visuals smoke failed: no CONDITION_VISUALS marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^CONDITION_VISUALS\ status=ok\ checks=[0-9]+\ pristine=1\ worn=1\ damaged=1\ repair=1\ reload=1\ readonly=1\ budget=1$ ]]; then
	echo "Condition visuals smoke contract mismatch: $LINE" >&2
	exit 1
fi

echo "CONDITION_VISUALS_SMOKE OK"
