#!/usr/bin/env bash
# Headless contract for tourism, the F1 Tourism row/summary, and the Shift+T
# tourism overlay mode (docs/100 B-53, docs/101).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

run() {
	timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://tourism_smoke.tscn -- --tourism-smoke 2>&1
}

FIRST="$(run)"
SECOND="$(run)"
LINE_A="$(grep '^TOURISM ' <<<"$FIRST" | tail -1 || true)"
LINE_B="$(grep '^TOURISM ' <<<"$SECOND" | tail -1 || true)"
if [[ ! "$LINE_A" =~ ^TOURISM\ status=ok\ checks=[0-9]+\ visitors=1\ overnight=1\ spend=1\ empty=1\ persist=1\ i18n=1$ ]]; then
	printf '%s\n' "$FIRST" >&2
	echo "Tourism smoke contract mismatch: ${LINE_A:-no marker}" >&2
	exit 1
fi
if [[ "$LINE_A" != "$LINE_B" ]]; then
	printf '%s\n' "$SECOND" >&2
	echo "Tourism smoke failed: runs differ" >&2
	exit 1
fi
if grep -Fq '!base.ui.' <<<"$FIRST"; then
	printf '%s\n' "$FIRST" >&2
	echo "Tourism smoke failed: missing translation key" >&2
	exit 1
fi
printf '%s\n' "$LINE_A"
echo "TOURISM_SMOKE status=ok"
