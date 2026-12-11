#!/usr/bin/env bash
# Frame-gate comparator smoke. No GPU and no Godot required: the comparator is
# exercised with two synthetic reports plus its own self-test.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/frame-gate-smoke.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

python3 "$ROOT/scripts/frame_compare.py" --self-test

write_report() {
	local path="$1" fps="$2" p95="$3" mode="$4"
	python3 - "$path" "$fps" "$p95" "$mode" <<'PY'
import json, sys
path, fps, p95, mode = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), sys.argv[4]
report = {
    "suite": "frame_probe",
    "mode": mode,
    "headless": mode == "headless",
    "route": {"id": "phase0_city_late"},
    "results": {"fps_avg": fps, "frametime_ms_p95": p95},
}
with open(path, "w", encoding="utf-8") as handle:
    json.dump(report, handle)
PY
}

write_report "$TMP_DIR/baseline.json" 60.0 16.0 windowed
write_report "$TMP_DIR/pass.json" 60.4 15.9 windowed
write_report "$TMP_DIR/fail.json" 54.0 18.5 windowed

OUTPUT="$("$ROOT/scripts/frame_gate.sh" --baseline "$TMP_DIR/baseline.json" \
	--reuse "$TMP_DIR/pass.json" --tolerance 5 --allow-headless)"
grep -qE '^FRAME_COMPARE status=ok baseline=60.0 candidate=60.4 ' <<<"$OUTPUT" || {
	echo "frame gate: pass contract mismatch" >&2
	echo "$OUTPUT" >&2
	exit 1
}
grep -qE '^FRAME_GATE status=ok ' <<<"$OUTPUT" || {
	echo "frame gate: missing gate marker" >&2
	exit 1
}

set +e
FAIL_OUTPUT="$("$ROOT/scripts/frame_gate.sh" --baseline "$TMP_DIR/baseline.json" \
	--reuse "$TMP_DIR/fail.json" --tolerance 5 --allow-headless 2>&1)"
FAIL_STATUS=$?
set -e
if [[ $FAIL_STATUS -eq 0 ]]; then
	echo "frame gate: regression should fail" >&2
	exit 1
fi
grep -qE '^FRAME_COMPARE status=error reason=(fps_regression|p95_regression)$' <<<"$FAIL_OUTPUT" || {
	echo "frame gate: regression contract mismatch" >&2
	echo "$FAIL_OUTPUT" >&2
	exit 1
}

echo "FRAME_GATE_SMOKE status=ok pass=1 fail=1"
