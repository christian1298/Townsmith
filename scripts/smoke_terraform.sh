#!/usr/bin/env bash
# Costed terrain brush HUD smoke (docs/101, docs/102, docs/43).
#
# Drives the real TerraformTool against the real bridge: preview cost grows
# with radius, Flatten writes exact heights and charges, Level smooths while
# preserving the height sum, water and completed placements are refused, the
# bounded LIFO undo stack (depth 8) restores exact checksums/treasury/refunds
# in reverse order, evicts the oldest safely, refuses stale terrain and new
# placements without mutation, resets on load/clear, the pad helpers work, and
# EN/DE strings stay within the pseudo bound. A second headless world scene run
# exercises the real Shift+T / Enter / Ctrl+Z keyboard path, pad controls,
# chip/a11y/i18n copy, photo-mode gating, and placement-clear reset.
#
# The scenes print:
#
#   TERRAFORM status=ok checks=<n> preview=1 flatten=1 level=1 water=1 charge=1 undo=1 pad=1 i18n=1
#   TERRAFORM_UNDO_STACK status=ok checks=<n> stack=1 undo=1 refund=1 cap=1 reset=1 stale=1 pad=1 i18n=1
#   TERRAFORM_WORLD_UNDO status=ok checks=<n> keyboard=1 pad=1 ui=1 a11y=1 photo=1 reset=1 i18n=1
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
STACK_LINE="$(grep -E '^TERRAFORM_UNDO_STACK ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$STACK_LINE" =~ ^TERRAFORM_UNDO_STACK\ status=ok\ checks=[0-9]+\ stack=1\ undo=1\ refund=1\ cap=1\ reset=1\ stale=1\ pad=1\ i18n=1$ ]]; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Terraform undo stack contract mismatch: ${STACK_LINE:-no marker}" >&2
	exit 1
fi
if ! grep -qE '^TERRAFORM_UNDO_STACK_SMOKE status=ok$' <<<"$OUTPUT"; then
	printf '%s\n' "$OUTPUT" >&2
	echo "Terraform undo stack smoke missing TERRAFORM_UNDO_STACK_SMOKE status=ok" >&2
	exit 1
fi

set +e
WORLD_OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://world_placement.tscn -- --terraform-undo-smoke 2>&1)"
WORLD_STATUS=$?
set -e

if [[ $WORLD_STATUS -ne 0 ]]; then
	printf '%s\n' "$WORLD_OUTPUT" >&2
	echo "Terraform world undo smoke failed: Godot exited with status $WORLD_STATUS" >&2
	exit 1
fi

WORLD_LINE="$(grep -E '^TERRAFORM_WORLD_UNDO ' <<<"$WORLD_OUTPUT" | tail -1 || true)"
if [[ ! "$WORLD_LINE" =~ ^TERRAFORM_WORLD_UNDO\ status=ok\ checks=[0-9]+\ keyboard=1\ pad=1\ ui=1\ a11y=1\ photo=1\ reset=1\ i18n=1$ ]]; then
	printf '%s\n' "$WORLD_OUTPUT" >&2
	echo "Terraform world undo contract mismatch: ${WORLD_LINE:-no marker}" >&2
	exit 1
fi
if ! grep -qE '^TERRAFORM_WORLD_UNDO_SMOKE status=ok$' <<<"$WORLD_OUTPUT"; then
	printf '%s\n' "$WORLD_OUTPUT" >&2
	echo "Terraform world undo smoke missing TERRAFORM_WORLD_UNDO_SMOKE status=ok" >&2
	exit 1
fi

printf '%s\n' "$LINE"
printf '%s\n' "$STACK_LINE"
printf '%s\n' "$WORLD_LINE"
echo "TERRAFORM_SMOKE status=ok"
echo "TERRAFORM_UNDO_STACK_SMOKE status=ok"
