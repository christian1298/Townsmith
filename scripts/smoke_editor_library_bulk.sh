#!/usr/bin/env bash
# Multi-package library delete contract (docs/98, docs/100).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-library-bulk.XXXXXX")"
trap 'rm -rf "$SANDBOX"' EXIT
set +e
OUTPUT="$(timeout 90s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- \
	--library-bulk-smoke --library-root "$SANDBOX/library" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Library bulk smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "EDITOR_LIBRARY_BULK " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^EDITOR_LIBRARY_BULK\ status=ok\ checks=[0-9]+\ deleted=2\ kept=1\ cancel=1$ ]]; then
	echo "Library bulk contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "EDITOR_LIBRARY_BULK_SMOKE status=ok"
