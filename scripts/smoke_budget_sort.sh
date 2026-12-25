#!/usr/bin/env bash
# Deterministic F1 Monthly budget breakdown row sort contract (Default, Name,
# Amount) layered on the read-only budget breakdown section.
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, and runs `godot/budget_sort_smoke.tscn` headless under a temp
# XDG_DATA_HOME so no save/profile data touches the developer profile. It
# requires:
#   BUDGET_SORT status=ok checks=<n> default=1 name=1 amount=1 tie=1 export=1 persist=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers exact Default canonical order/headers, localized Name ascending with
# key ties, Amount absolute descending with zero valid and unavailable last,
# Copy/Export TSV staying canonical full-model order independent of sort,
# refresh preservation/re-sort, focused/expanded row survival, dashboard open/
# close reset, Sort focus/pad/keyboard cycling (Left/Right), Ctrl+C, photo-mode
# hide/refusal, EN/DE/pseudo bounds, and unchanged checksums/save bytes.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"

set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://budget_sort_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Budget sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

if grep -Fq '!base.ui.' <<<"$OUTPUT"; then
	echo "Budget sort smoke failed: missing translation key" >&2
	exit 1
fi

LINE="$(grep '^BUDGET_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^BUDGET_SORT\ status=ok\ checks=[0-9]+\ default=1\ name=1\ amount=1\ tie=1\ export=1\ persist=1\ focus=1\ pad=1\ i18n=1\ readonly=1$ ]]; then
	echo "Budget sort smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "BUDGET_SORT_SMOKE OK"
