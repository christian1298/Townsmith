#!/usr/bin/env bash
# Headless contract for the pause controls reference's live action filter
# (docs/102 §2.2, docs/100 F-3c).
#
# Runs with a fixed 60 fps clock so the Reduced-motion instant reveal is
# deterministic and prints:
#
#   CONTROLS_FILTER status=ok checks=<n> label=1 id=1 key=1 group=1 empty=1 clear=1 focus=1 pad=1 i18n=1
#
# Covers live typing by localized label, raw action id, key text, pad button
# text, and group/category; trimmed case-insensitive matching; deterministic
# order and hidden empty groups; localized count and no-match states; Clear
# and whitespace-only reset; filtered scrolling clamps; focus ring/Tab/pad;
# Esc/B and pad B close with focus restoration; EN/DE bounds; and unchanged
# bindings, InputMap, settings, and pause state.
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
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" res://controls_filter_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Controls filter smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "CONTROLS_FILTER " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^CONTROLS_FILTER\ status=ok\ checks=[0-9]+\ label=1\ id=1\ key=1\ group=1\ empty=1\ clear=1\ focus=1\ pad=1\ i18n=1$ ]]; then
	echo "Controls filter contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "CONTROLS_FILTER_SMOKE OK"
