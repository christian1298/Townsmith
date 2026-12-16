#!/usr/bin/env bash
# Environment gameplay Settings rows smoke (docs/102, docs/100 B-81).
#
# Covers Day/night cycle, Weather visuals, and Weather affects simulation as
# real main-menu Settings rows over an isolated profile: live preview, Cancel,
# Save, Reset defaults, the pause-menu audio save preserving them, EN/DE labels
# and bounded a11y descriptions, and the keyboard/pad focus chain.
#
# Requires:
#   ENV_SETTINGS_ROWS status=ok checks=<n> daynight=1 weather=1 sim=1 live=1
#     persist=1 cancel=1 reset=1 pad=1 i18n=1
#   ENV_SETTINGS_ROWS_SMOKE status=ok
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

set +e
OUTPUT="$(timeout 90s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://env_settings_rows_smoke.tscn -- --profile env_settings_rows_smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Environment settings rows smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^ENV_SETTINGS_ROWS status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Environment settings rows smoke failed: no ENV_SETTINGS_ROWS marker" >&2
	exit 1
fi
CONTRACT='^ENV_SETTINGS_ROWS status=ok checks=[0-9]+ daynight=1 weather=1 sim=1 live=1 persist=1 cancel=1 reset=1 pad=1 i18n=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Environment settings rows contract mismatch: $LINE" >&2
	exit 1
fi
if grep -q '^ENV_SETTINGS_ROWS_FAIL ' <<<"$OUTPUT"; then
	echo "Environment settings rows smoke failed: a check reported a failure" >&2
	exit 1
fi
if ! grep -qx 'ENV_SETTINGS_ROWS_SMOKE status=ok' <<<"$OUTPUT"; then
	echo "Environment settings rows smoke failed: no ENV_SETTINGS_ROWS_SMOKE marker" >&2
	exit 1
fi

echo "$LINE"
echo "ENV_SETTINGS_ROWS_SMOKE status=ok"
