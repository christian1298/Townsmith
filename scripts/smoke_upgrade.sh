#!/usr/bin/env bash
# Headless material upgrade contract (docs/100 B-53, docs/101).
#
# Boots the real world scene and drives Shift+G -> detail card Upgrade section
# -> inline confirm -> bridge upgrade_apply: preview rows and predicted
# story/height change, read-only preview, a11y bounds, confirm copy/default
# Cancel, exact charge with id/condition/capacity preserved, insufficient-funds
# refusal, pad cancel/close, save/load persistence, and EN/DE copy.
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
if [[ ! -d "$ROOT/godot/.godot" ]] \
	|| ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 300s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://upgrade_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -40

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Upgrade smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^UPGRADE ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^UPGRADE\ status=ok\ checks=[0-9]+\ preview=1\ apply=1\ cost=1\ funds=1\ detail=1\ pad=1\ persist=1\ i18n=1$ ]]; then
	echo "Upgrade smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
if ! grep -qE '^UPGRADE_SMOKE status=ok$' <<<"$OUTPUT"; then
	echo "Upgrade smoke missing UPGRADE_SMOKE status=ok" >&2
	exit 1
fi
echo "UPGRADE_SMOKE status=ok"
