#!/usr/bin/env bash
# Chunk rebuild budget profiler contracts (docs/15).
#
# Headless, deterministic, no display. Builds the debug GDExtension, runs the
# smoke scene once, and requires the canonical marker:
#   CHUNK_BUDGET_SMOKE status=ok budget=1 defer=1 stable=1 marker=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the very first headless import while creating the
# project cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://chunk_budget_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT" >"$OUT/smoke.log"
cat "$OUT/smoke.log"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Chunk budget smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
if ! grep -q '^CHUNK_BUDGET_SMOKE status=ok budget=1 defer=1 stable=1 marker=1$' "$OUT/smoke.log"; then
	echo "Chunk budget smoke failed: canonical marker missing" >&2
	exit 1
fi
