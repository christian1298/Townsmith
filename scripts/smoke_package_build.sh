#!/usr/bin/env bash
# Structural package/export check (docs/08, docs/101).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
OUTPUT="$(GODOT="$GODOT_BIN" TMPDIR="${TMPDIR:-/tmp}" "$ROOT/scripts/package_build.sh" --check 2>&1)"
printf '%s\n' "$OUTPUT"
LINE="$(grep "PACKAGE_BUILD " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" || "$LINE" != *"status=ok"* ]]; then
	echo "Package check failed: $LINE" >&2
	exit 1
fi
echo "PACKAGE_BUILD_SMOKE status=ok"
