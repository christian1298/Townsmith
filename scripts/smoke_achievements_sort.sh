#!/usr/bin/env bash
# Achievements deterministic sort contract (docs/100 B-58, docs/102).
#
# Builds the debug GDExtension if missing, imports once with the usual clean
# worktree retry, and runs `godot/achievements_sort_smoke.tscn` headless under
# a temp XDG_DATA_HOME so save/load never touches the developer's slots. It
# requires:
#   ACHIEVEMENTS_SORT status=ok checks=<n> default=1 name=1 progress=1 status=1 filter=1 tie=1 persist=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers Default (legacy earned-before-locked grouped order), Name A-Z
# (localized case-insensitive with id tie-break), Progress (clamped completion
# percent descending, raw progress then id tie-break), Status (claimed, earned,
# locked), filter-then-sort counts/Claim all semantics, tie-break determinism,
# refresh persistence and reset on open, Tab/arrow/D-pad/RTL focus wrap,
# EN/DE/pseudo bounded a11y, empty/no-match, photo hide/refuse, and unchanged
# bridge/store checksums plus saved world bytes.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "Building debug GDExtension..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://achievements_sort_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Achievements sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^ACHIEVEMENTS_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^ACHIEVEMENTS_SORT\ status=ok\ checks=[0-9]+\ default=1\ name=1\ progress=1\ status=1\ filter=1\ tie=1\ persist=1\ focus=1\ pad=1\ i18n=1\ readonly=1$ ]]; then
	echo "Achievements sort smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "ACHIEVEMENTS_SORT_SMOKE status=ok"
