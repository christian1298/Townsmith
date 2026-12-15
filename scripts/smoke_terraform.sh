#!/usr/bin/env bash
# Costed terrain brush HUD smoke (docs/101, docs/102).
#
# Drives the real TerraformTool against the real bridge: preview cost grows
# with radius, Flatten writes exact heights and charges, Level smooths while
# preserving the height sum, water and completed placements are refused, the
# token undo restores the delta checksum, the pad helpers work, and EN/DE
# strings stay within the pseudo bound. The scene prints one marker:
#
#   TERRAFORM status=ok checks=<n> preview=1 flatten=1 level=1 water=1 charge=1 undo=1 pad=1 i18n=1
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
	res://terraform_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e

if [[ $GODOT_STATUS -ne 0 ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Terraform smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^TERRAFORM ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^TERRAFORM\ status=ok\ checks=[0-9]+\ preview=1\ flatten=1\ level=1\ water=1\ charge=1\ undo=1\ pad=1\ i18n=1$ ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Terraform smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
printf '%s\n' "$LINE"
echo "TERRAFORM_SMOKE status=ok"
