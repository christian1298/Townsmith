#!/usr/bin/env bash
# Crash-report wrapper self-test (docs/103).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
OUTPUT="$(./scripts/crash_report.sh --self-test 2>&1)"
printf '%s\n' "$OUTPUT"
LINE="$(grep "CRASH_REPORT_SELFTEST " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" || "$LINE" != *"status=ok"* ]]; then
	echo "Crash report self-test failed" >&2
	exit 1
fi
echo "CRASH_REPORT_SMOKE status=ok"
