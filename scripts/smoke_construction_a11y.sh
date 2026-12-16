#!/usr/bin/env bash
# Headless smoke for construction completion announcements (docs/100 Route B,
# docs/101, docs/102).
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), and runs `godot/construction_a11y_smoke.tscn` headless.
# It requires: one completion announced exactly once with the building name,
# three completions coalesced into one line, the construction notification
# preference to silence the line, no replay after a refresh or load, EN/DE
# text, a polite live region, and real named-district burst grouping with a
# deterministic bounded summary.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 300s "$GODOT_BIN" --headless --path "$ROOT/godot" res://construction_a11y_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Construction a11y smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^CONSTRUCTION_A11Y status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Construction a11y smoke failed: no CONSTRUCTION_A11Y marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^CONSTRUCTION_A11Y\ status=ok\ checks=[0-9]+\ single=1\ batch=1\ pref=1\ dup=0\ i18n=1$ ]]; then
	echo "Construction a11y smoke contract mismatch: $LINE" >&2
	exit 1
fi

GROUP_LINE="$(grep '^CONSTRUCTION_A11Y_GROUP status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$GROUP_LINE" ]]; then
	echo "Construction a11y smoke failed: no CONSTRUCTION_A11Y_GROUP marker" >&2
	exit 1
fi
if [[ ! "$GROUP_LINE" =~ ^CONSTRUCTION_A11Y_GROUP\ status=ok\ checks=[0-9]+\ split=1\ mixed=1\ order=1\ bounded=1\ i18n=1$ ]]; then
	echo "Construction a11y smoke contract mismatch: $GROUP_LINE" >&2
	exit 1
fi

if ! grep -qx 'CONSTRUCTION_A11Y_SMOKE status=ok' <<<"$OUTPUT"; then
	echo "Construction a11y smoke failed: no CONSTRUCTION_A11Y_SMOKE status=ok marker" >&2
	exit 1
fi

echo "CONSTRUCTION_A11Y_SMOKE OK"
