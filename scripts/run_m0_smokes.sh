#!/usr/bin/env bash
# Run one deterministic shard of the canonical M0 smoke list.
#
# Usage: scripts/run_m0_smokes.sh SHARD SHARDS
#        scripts/run_m0_smokes.sh --names   # canonical smoke names for drift checks
#
# The list itself lives in scripts/m0_smoke_list.sh; this wrapper only slices
# it modulo SHARDS so CI can spread the seventeen contracts across a few jobs
# without duplicating the list or building Godot for each smoke.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ "${1:-}" == "--names" ]]; then
	bash ./scripts/m0_smoke_list.sh --names
	exit 0
fi

SHARD="${1:-0}"
SHARDS="${2:-1}"
if [[ ! "$SHARD" =~ ^[0-9]+$ || ! "$SHARDS" =~ ^[0-9]+$ || "$SHARDS" -lt 1 || "$SHARD" -ge "$SHARDS" ]]; then
	echo "Usage: $0 SHARD SHARDS (0 <= SHARD < SHARDS)" >&2
	exit 2
fi

mapfile -t smokes < <(bash ./scripts/m0_smoke_list.sh --names)
count=0
for index in "${!smokes[@]}"; do
	if (( index % SHARDS != SHARD )); then
		continue
	fi
	smoke="${smokes[$index]}"
	echo "== $smoke (shard $SHARD/$SHARDS) =="
	if ! timeout --kill-after=15s 300s bash "./scripts/smoke_$smoke.sh"; then
		echo "M0_SMOKE_SHARD status=error shard=$SHARD step=$smoke" >&2
		exit 1
	fi
	count=$((count + 1))
done
echo "M0_SMOKE_SHARD status=ok shard=$SHARD shards=$SHARDS count=$count"
