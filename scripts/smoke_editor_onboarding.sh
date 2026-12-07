#!/usr/bin/env bash
# First-run onboarding card smoke (docs/98 §15).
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
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
# Keep user:// (and the seen flag) out of the real profile.
XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT
set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 90s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --onboarding-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Onboarding smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "EDITOR_ONBOARDING " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Onboarding smoke failed: no marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^EDITOR_ONBOARDING\ status=ok\ checks=[0-9]+\ first=1\ seen=1$ ]]; then
	echo "Onboarding smoke contract mismatch: $LINE" >&2
	exit 1
fi
echo "EDITOR_ONBOARDING_SMOKE status=ok"
