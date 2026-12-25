#!/usr/bin/env bash
# Resource-pack list deterministic sort contract (docs/06 §6.0).
#
# Runs `godot/resource_packs_sort_smoke.tscn` headless under a temp
# XDG_DATA_HOME and requires:
#   RESOURCE_PACKS_SORT status=ok checks=<n> default=1 name=1 source=1 files=1 size=1 cycle=1 tie=1 display=1 focus=1 i18n=1 readonly=1
#   RESOURCE_PACKS_SORT_SMOKE status=ok
#
# Covers Default loader-order preservation, Name/Source/Files/Size exact orders
# with ID-then-name tie-breakers, input-order determinism, cycle wrap, the
# displayed list sharing the active order, focus-ring neighbors and D-pad
# cycling, EN/DE indicators with bounded a11y copy, and no writes.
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

# Godot 4.7 can abort the first headless import in a clean worktree. Retry once.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://resource_packs_sort_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Resource packs sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^RESOURCE_PACKS_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^RESOURCE_PACKS_SORT status=ok checks=[0-9]+ default=1 name=1 source=1 files=1 size=1 cycle=1 tie=1 display=1 focus=1 i18n=1 readonly=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Resource packs sort contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "$LINE"
echo "RESOURCE_PACKS_SORT_SMOKE status=ok"
