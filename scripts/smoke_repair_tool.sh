#!/usr/bin/env bash
# Headless zoning contract (docs/02, docs/100, D-050).
#
# Drives the real bridge: paint/erase batches, deterministic checksums, mix
# derivation, the optional world-save field, the empty-world byte guarantee,
# and the overlay/legend class used by the world scene.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import in a clean worktree.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	-s res://repair_tool_smoke.gd 2>&1)"
GODOT_STATUS=$?
set -e

if [[ $GODOT_STATUS -ne 0 ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Repair tool smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^REPAIR_TOOL ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^REPAIR_TOOL\ status=ok\ checks=[0-9]+\ preview=1\ charge=1\ restore=1\ funds=1\ full=1\ i18n=1$ ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Repair tool smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
printf '%s\n' "$LINE"
