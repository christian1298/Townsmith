#!/usr/bin/env bash
# Smoke the rollback chain checker (docs/106 - Rollback Runbook.md).
#
#   ./scripts/smoke_rollback_check.sh
#
# Runs only the built-in stub cases: no real save and no server build are
# required. Output ends with ROLLBACK_CHECK_SMOKE status=ok.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHECK="$ROOT/scripts/rollback_check.sh"

if [[ ! -x "$CHECK" ]]; then
	echo "smoke_rollback_check: missing or not executable: $CHECK" >&2
	exit 2
fi

RESULT="$("$CHECK" --self-test)"
printf '%s\n' "$RESULT"
grep -q '^ROLLBACK_CHECK_SELFTEST status=ok ' <<<"$RESULT" || {
	echo "smoke_rollback_check: self-test did not pass" >&2
	exit 2
}
grep -q 'cases=' <<<"$RESULT" || {
	echo "smoke_rollback_check: self-test reported no cases" >&2
	exit 2
}

echo "ROLLBACK_CHECK_SMOKE status=ok"
