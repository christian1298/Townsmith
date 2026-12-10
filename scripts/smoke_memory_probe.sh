#!/usr/bin/env bash
# Memory probe smoke (docs/15).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
OUTPUT="$(cargo run -q -p townsmith-bench --bin memory -- --smoke --json "$TMP/memory.json" --markdown "$TMP/memory.md" 2>&1)"
printf '%s\n' "$OUTPUT"
LINE="$(grep "MEMORY_PROBE " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^MEMORY_PROBE\ scenario=smoke\ peak_mb=[0-9.]+\ delta_mb=[0-9.]+\ status=ok$ ]]; then
	echo "Memory probe contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
python3 - "$TMP/memory.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
for key in ("rss_peak_mb", "rss_delta_mb", "rss_start_mb", "scenario", "status"):
    assert key in data, key
assert data["status"] == "ok"
PY
echo "MEMORY_PROBE_SMOKE status=ok"
