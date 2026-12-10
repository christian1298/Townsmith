#!/usr/bin/env bash
# Peak-memory probe for the core city/save/streaming paths (evidence only).
# Usage: memory_probe.sh [--scenario city|save|streaming|all]... [--smoke] [--out DIR]
# Prints one MEMORY_PROBE marker line per scenario.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCENARIOS=()
SMOKE=0
OUT_DIR="$ROOT/benchmarks/results/memory_probe"
while [[ $# -gt 0 ]]; do
	case "$1" in
		--scenario)
			case "${2:?}" in
				all) SCENARIOS+=(city save streaming) ;;
				city|save|streaming) SCENARIOS+=("$2") ;;
				*) echo "unknown scenario: $2" >&2; exit 2 ;;
			esac
			shift 2 ;;
		--all) SCENARIOS+=(city save streaming); shift ;;
		--smoke) SMOKE=1; shift ;;
		--out) OUT_DIR="${2:?}"; shift 2 ;;
		--help|-h) sed -n '2,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac
done
if [[ ${#SCENARIOS[@]} -eq 0 ]]; then
	SCENARIOS=(city)
fi
mkdir -p "$OUT_DIR"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
for SCENARIO in "${SCENARIOS[@]}"; do
	JSON="$OUT_DIR/memory_${SCENARIO}_${STAMP}.json"
	MD="$OUT_DIR/memory_${SCENARIO}_${STAMP}.md"
	ARGS=(--scenario "$SCENARIO" --json "$JSON" --markdown "$MD")
	[[ $SMOKE -eq 1 ]] && ARGS+=(--smoke)
	cargo run -q --release -p townsmith-bench --bin memory -- "${ARGS[@]}"
done
