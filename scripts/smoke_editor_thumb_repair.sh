#!/usr/bin/env bash
# Library thumbnail repair smoke (docs/98 §18).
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

# Godot 4.7 can abort the very first headless import while creating the
# project cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
mkdir -p "$TMP_ROOT/data" "$TMP_ROOT/library"

set +e
OUTPUT="$(XDG_DATA_HOME="$TMP_ROOT/data" timeout 120s "$GODOT_BIN" --headless \
	--path "$ROOT/godot" res://editor.tscn -- \
	--thumbnail-repair-smoke --library-root "$TMP_ROOT/library" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Thumbnail repair smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "EDITOR_THUMBNAIL_REPAIR " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Thumbnail repair smoke failed: no marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^EDITOR_THUMBNAIL_REPAIR\ status=ok\ checks=[0-9]+\ repaired=[0-9]+\ skipped=[0-9]+$ ]]; then
	echo "Thumbnail repair smoke contract mismatch: $LINE" >&2
	exit 1
fi
echo "EDITOR_THUMBNAIL_REPAIR_SMOKE status=ok"
