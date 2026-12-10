#!/usr/bin/env bash
# Short four-player soak check (docs/87).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
OUT="${TMPDIR:-/tmp}/townsmith-soak-smoke-$$"
PORT="${SOAK_PORT:-47193}"
mkdir -p "$OUT"
set +e
OUTPUT="$(GODOT="$GODOT_BIN" TMPDIR="${TMPDIR:-/tmp}" SOAK_PORT="$PORT" \
	timeout 180s "$ROOT/scripts/soak_24h.sh" --smoke --out "$OUT" 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT" | tail -20
if [[ $STATUS -ne 0 ]]; then
	echo "Soak smoke failed: exit $STATUS" >&2
	exit 1
fi
grep -q "^SOAK_24H status=ok" <<<"$OUTPUT" || { echo "Soak smoke failed: status" >&2; exit 1; }
grep -q "^SOAK_24H_SMOKE status=ok clients=4 server=ok report=" <<<"$OUTPUT" || { echo "Soak smoke failed: marker" >&2; exit 1; }
echo "SOAK_24H_SMOKE_CHECK status=ok"
