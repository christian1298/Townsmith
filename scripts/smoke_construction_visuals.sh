#!/usr/bin/env bash
# Headless smoke for the in-world construction phase visuals.
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), and runs `godot/construction_visuals_smoke.tscn` headless.
# It requires: no overlay before a placement, an overlay at foundation, a
# changed overlay between phases, a paused refresh that changes nothing, the
# overlay gone on completion, and an unchanged placement/construction checksum.
# It also requires at least two concurrent sites to be drawn, plus the
# presentation-only distance cull (240 m), deterministic nearest-site budget
# (256, placement-id tie-break), modest lists drawn in full, stale/completed or
# removed site cleanup, no node/mesh leaks across repeated refresh, truncated
# counts on a 5,120-site synthetic set, and unchanged checksums
# (`CONSTRUCTION_VISUALS_BUDGET ...` and `CONSTRUCTION_BUDGET ...`).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" res://construction_visuals_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Construction visuals smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^CONSTRUCTION_VISUALS status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Construction visuals smoke failed: no CONSTRUCTION_VISUALS marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^CONSTRUCTION_VISUALS\ status=ok\ checks=[0-9]+\ sites=2\ foundation_meshes=[1-9][0-9]*\ structure_meshes=[1-9][0-9]*\ placement_checksum=[0-9a-f]{16}$ ]]; then
	echo "Construction visuals smoke contract mismatch: $LINE" >&2
	exit 1
fi

BUDGET_LINE="$(grep '^CONSTRUCTION_VISUALS_BUDGET status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$BUDGET_LINE" ]]; then
	echo "Construction visuals smoke failed: no CONSTRUCTION_VISUALS_BUDGET marker" >&2
	exit 1
fi
if [[ ! "$BUDGET_LINE" =~ ^CONSTRUCTION_VISUALS_BUDGET\ status=ok\ checks=[0-9]+\ distance=1\ budget=1\ nearest=1\ tie=1\ truncated=1\ readonly=1$ ]]; then
	echo "Construction visuals smoke budget contract mismatch: $BUDGET_LINE" >&2
	exit 1
fi

BUDGET_MARKER="$(grep '^CONSTRUCTION_BUDGET status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$BUDGET_MARKER" ]]; then
	echo "Construction visuals smoke failed: no CONSTRUCTION_BUDGET marker" >&2
	exit 1
fi
if [[ ! "$BUDGET_MARKER" =~ ^CONSTRUCTION_BUDGET\ status=ok\ checks=[0-9]+\ budget=256\ distance=1\ modest=1\ nearest=1\ tie=1\ truncated=1\ camera=1\ stale=1\ leak=1\ readonly=1$ ]]; then
	echo "Construction visuals smoke budget contract mismatch: $BUDGET_MARKER" >&2
	exit 1
fi

if ! grep -qx 'CONSTRUCTION_VISUALS_SMOKE status=ok' <<<"$OUTPUT"; then
	echo "Construction visuals smoke failed: no CONSTRUCTION_VISUALS_SMOKE status=ok marker" >&2
	exit 1
fi

echo "CONSTRUCTION_VISUALS_SMOKE OK"
