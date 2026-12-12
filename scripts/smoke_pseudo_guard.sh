#!/usr/bin/env bash
# Pseudo-locale + string-bound guard (docs/16, docs/86).
#
# Runs the pseudo-localization gate over all three runtime tables and re-runs
# its own self-test. This is the check CI runs before a release build; it is
# read-only and writes no repository files.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MAX_LENGTH="${PSEUDO_MAX_LENGTH:-120}"

set +e
OUTPUT="$(python3 "$ROOT/scripts/check_pseudo_locale.py" --max-length "$MAX_LENGTH" 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $STATUS -ne 0 ]]; then
	echo "PSEUDO_GUARD status=error reason=gate" >&2
	exit 1
fi
LINE="$(grep -E '^PSEUDO_LOCALE ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^PSEUDO_LOCALE\ editor=[0-9]+\ world=[0-9]+\ content=[0-9]+\ long=[0-9]+\ status=ok$ ]]; then
	echo "PSEUDO_GUARD status=error reason=marker" >&2
	exit 1
fi
if ! python3 "$ROOT/scripts/check_pseudo_locale.py" --self-test >/dev/null 2>&1; then
	echo "PSEUDO_GUARD status=error reason=self_test" >&2
	exit 1
fi
echo "PSEUDO_GUARD status=ok max_length=$MAX_LENGTH"
