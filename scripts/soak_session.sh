#!/usr/bin/env bash
# Deterministic long-session soak (docs/15, docs/101).
#
# Usage:
#   ./scripts/soak_session.sh [--days N] [--runs N] [--smoke]
#
# The default run advances 30 game days, saves/reloads every 5 days, and
# writes a JSON report under benchmarks/results/soak/. It exits nonzero on
# checksum drift, a failed save, or leftover .tmp files.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DAYS=30
DAYS_SET=0
RUNS=1
SMOKE=0

while [[ $# -gt 0 ]]; do
	case "$1" in
		--days) DAYS="$2"; DAYS_SET=1; shift 2 ;;
		--runs) RUNS="$2"; shift 2 ;;
		--smoke) SMOKE=1; shift ;;
		-h|--help)
			sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac
done

OUT_DIR="$ROOT/benchmarks/results/soak"
mkdir -p "$OUT_DIR"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
REPORT="$OUT_DIR/soak_${STAMP}.json"

ARGS=(--days "$DAYS" --runs "$RUNS" --report "$REPORT")
if [[ $SMOKE -eq 1 && $DAYS_SET -eq 0 ]]; then
	DAYS=1
fi
ARGS=(--days "$DAYS" --runs "$RUNS" --report "$REPORT")
if [[ $SMOKE -eq 1 ]]; then
	ARGS+=(--smoke)
fi

set +e
OUTPUT="$(TMPDIR="${TMPDIR:-/var/tmp}" cargo run -q --manifest-path "$ROOT/Cargo.toml" \
	-p townsmith-bench --bin soak -- "${ARGS[@]}" 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

MARKER="$(grep '^SOAK ' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$MARKER" ]]; then
	echo "Soak failed: no marker" >&2
	exit 1
fi
if [[ "$MARKER" != *"drift=0"* || "$MARKER" != *"status=ok"* ]]; then
	echo "Soak failed: $MARKER" >&2
	exit 1
fi
if [[ $STATUS -ne 0 ]]; then
	echo "Soak failed: binary exited with $STATUS" >&2
	exit 1
fi
echo "SOAK_SESSION status=ok report=$REPORT"
