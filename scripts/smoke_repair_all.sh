#!/usr/bin/env bash
# Headless batch repair workflow contract (docs/100 B-83, docs/101).
#
# Boots the real world scene in an isolated user data directory and drives the
# F1 Maintenance section: read-only preview count/cost/skips, Cancel-default
# inline confirmation naming the exact count and cost, one authoritative batch
# charge that resets both conditions and anchors, atomic zero-eligible and
# insufficient-funds refusals, save/load persistence, Cancel/Esc/B/pad cancel
# with focus restoration, photo-mode hiding/blocking, Reduced-motion instant
# reveal, and EN/DE plus pseudo-bound a11y names.
#
# Success:
#   REPAIR_ALL status=ok checks=<n> preview=1 count=2 confirm=1 charge=1 atomic=1 funds=1 persist=1 cancel=1 pad=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 300s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://repair_all_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e

printf '%s\n' "$OUTPUT" | tail -50

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Repair all smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep -E '^REPAIR_ALL ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^REPAIR_ALL\ status=ok\ checks=[0-9]+\ preview=1\ count=2\ confirm=1\ charge=1\ atomic=1\ funds=1\ persist=1\ cancel=1\ pad=1\ i18n=1$ ]]; then
	echo "Repair all smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
printf '%s\n' "$LINE"
