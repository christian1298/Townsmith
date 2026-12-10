#!/usr/bin/env bash
# Smoke the deterministic playtest triage summary (docs/66 - Playtest Kit.md §9).
#
# Runs the built-in triage fixtures, then ranks every capture in the report
# directory (default docs/playtest, PLAYTEST_DIR overrides) when any exist. With
# no captures the triage step is skipped and the run still succeeds.
#
#   ./scripts/smoke_playtest_triage.sh
#   PLAYTEST_DIR=/tmp/captures ./scripts/smoke_playtest_triage.sh
#
# Output ends with PLAYTEST_TRIAGE_SMOKE status=ok. The triage is
# observation-only: it ranks what an observer already recorded.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TRIAGE="$ROOT/scripts/playtest_triage.py"
REPORT_DIR="${PLAYTEST_DIR:-$ROOT/docs/playtest}"

if [[ ! -f "$TRIAGE" ]]; then
	echo "smoke_playtest_triage: missing $TRIAGE" >&2
	exit 2
fi

SELFTEST="$(python3 "$TRIAGE" --self-test)"
printf '%s\n' "$SELFTEST"
if ! grep -q 'PLAYTEST_TRIAGE_SELFTEST status=ok' <<<"$SELFTEST"; then
	echo "smoke_playtest_triage: self-test did not pass" >&2
	exit 2
fi

shopt -s nullglob
REPORTS=("$REPORT_DIR"/*.json)
CAPTURES=${#REPORTS[@]}

if [[ "$CAPTURES" -eq 0 ]]; then
	echo "triage: no captures in $REPORT_DIR (captures=0)"
else
	TMP="$(mktemp -d)"
	trap 'rm -rf "$TMP"' EXIT
	# Print the Markdown table and keep a copy to prove --out works.
	python3 "$TRIAGE" "${REPORTS[@]}" --out "$TMP/triage.md"
	test -s "$TMP/triage.md" || {
		echo "smoke_playtest_triage: --out wrote no Markdown" >&2
		exit 2
	}
	echo "triage: captures=$CAPTURES markdown=$TMP/triage.md"
fi

echo "PLAYTEST_TRIAGE_SMOKE status=ok"
