#!/usr/bin/env bash
# Live-pack placement pricing smoke (D-045).
#
# Prices one deterministic package three ways in a headless server:
#   * base-only world: the blueprint's authored stats.material_cost;
#   * live copper:age pack: the registry's cost_per_litre;
#   * forged low authored cost: overridden by the server-side derivation.
#
# Expects exactly:
#   LIVE_PACK_PRICING status=ok base=1 pack=1 forged=1 derived=1 checksum=<16 hex>
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

OUTPUT="$(cargo run -q -p townsmith-server -- --live-pricing-smoke 2>&1)"
printf '%s\n' "$OUTPUT"

if ! grep -Eq '^LIVE_PACK_PRICING status=ok base=1 pack=1 forged=1 derived=1 checksum=[0-9a-f]{16}$' <<<"$OUTPUT"; then
  echo "LIVE_PACK_PRICING status=error reason=marker" >&2
  exit 1
fi
