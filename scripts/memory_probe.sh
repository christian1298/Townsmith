#!/usr/bin/env bash
# Peak-memory probe for the core simulation/save paths (evidence only).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCENARIO="city"
SMOKE=0
OUT_DIR="$ROOT/benchmarks/results/memory_probe"
while [[ $# -gt 0 ]]; do
	case "$1" in
		--scenario) SCENARIO="${2:?}"; shift 2 ;;
		--smoke) SMOKE=1; shift ;;
		--out) OUT_DIR="${2:?}"; shift 2 ;;
		--help|-h) sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac
done
mkdir -p "$OUT_DIR"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
JSON="$OUT_DIR/memory_${SCENARIO}_${STAMP}.json"
MD="$OUT_DIR/memory_${SCENARIO}_${STAMP}.md"
ARGS=(--scenario "$SCENARIO" --json "$JSON" --markdown "$MD")
[[ $SMOKE -eq 1 ]] && ARGS+=(--smoke)
cargo run -q --release -p townsmith-bench --bin memory -- "${ARGS[@]}"
