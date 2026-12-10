#!/usr/bin/env bash
# Memory probe smoke (docs/15): all three scenarios in --smoke mode.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
OUTPUT="$("$ROOT/scripts/memory_probe.sh" --scenario all --smoke --out "$TMP" 2>&1)"
printf '%s\n' "$OUTPUT"
for SCENARIO in city save streaming; do
	# The city smoke keeps its historical `scenario=smoke` marker.
	MARKER="$SCENARIO"
	[[ "$SCENARIO" == "city" ]] && MARKER="smoke"
	LINE="$(grep "^MEMORY_PROBE scenario=${MARKER} " <<<"$OUTPUT" | tail -1 || true)"
	if [[ ! "$LINE" =~ ^MEMORY_PROBE\ scenario=${MARKER}\ peak_mb=[0-9.]+\ delta_mb=[0-9.]+\ status=ok$ ]]; then
		echo "Memory probe contract mismatch for ${SCENARIO}: ${LINE:-no marker}" >&2
		exit 1
	fi
done
python3 - "$TMP" <<'PY'
import glob, json, os, sys
reports = sorted(glob.glob(os.path.join(sys.argv[1], "memory_*.json")))
assert len(reports) == 3, reports
for path in reports:
    data = json.load(open(path))
    for key in ("rss_peak_mb", "rss_delta_mb", "rss_start_mb", "scenario", "status", "deterministic"):
        assert key in data, (path, key)
    assert data["status"] == "ok", path
    assert data["deterministic"] is True, path
    assert data["scenario"] in ("city", "save", "streaming"), path
PY
echo "MEMORY_PROBE_SMOKE status=ok scenarios=3"
