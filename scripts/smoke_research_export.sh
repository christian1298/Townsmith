#!/usr/bin/env bash
# Headless contract for the Research tree Copy and Export TSV actions
# (docs/61, docs/100, docs/101).
#
# Builds the debug GDExtension if needed, imports once with the clean-worktree
# retry, and runs `godot/research_export_smoke.tscn` headless under a temp
# XDG_DATA_HOME so export/save files never touch the developer profile. It
# requires:
#
#   RESEARCH_EXPORT status=ok checks=<n> copy=1 export=1 rows=1 escape=1 empty=1 bounds=1 focus=1 pad=1 filter=1 i18n=1 readonly=1
#
# Covers exact copy==export TSV content, deterministic full-tree order
# independent of search/status filter, standard TSV escaping, `—` + reason for
# absent values, empty/unavailable refusals, invalid-dir cleanup, atomic
# `.tmp` overwrite, 1024-row / 1 MiB caps, focusable Copy/Export with
# keyboard/pad/Ctrl+C, EN/DE/pseudo bounds, and unchanged checksums/save files.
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

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"

set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://research_export_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Research export smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
if grep -Fq '!base.ui.' <<<"$OUTPUT"; then
	echo "Research export smoke failed: missing translation key" >&2
	exit 1
fi

LINE="$(grep '^RESEARCH_EXPORT status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^RESEARCH_EXPORT\ status=ok\ checks=[0-9]+\ copy=1\ export=1\ rows=1\ escape=1\ empty=1\ bounds=1\ focus=1\ pad=1\ filter=1\ i18n=1\ readonly=1$ ]]; then
	echo "Research export contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "RESEARCH_EXPORT_SMOKE status=ok"
