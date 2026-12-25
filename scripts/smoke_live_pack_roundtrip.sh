#!/usr/bin/env bash
# Live-pack placed-building save/load roundtrip smoke (D-045, docs/91 §10).
#
# Places one deterministic building priced from the committed copper:age
# materials, saves it through the real atomic outer-v3 save path, reloads it
# with the same live pack, and checks fail-closed missing/mismatch paths.
# Runs the CLI twice and requires identical output, marker, and exit 0.
#
# Expects exactly:
#   LIVE_PACK_ROUNDTRIP status=ok pack=copper:age placed=1 cost=1 site=1 treasury=1 save=1 reload=1 placement=1 identity=1 missing=1 readonly=1 mismatch=1 base=1 checksum=<16 hex> content=blake3:<64 hex>
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

cargo build -q -p townsmith-server
FIRST="$(cargo run -q -p townsmith-server -- --live-roundtrip-smoke 2>&1)"
SECOND="$(cargo run -q -p townsmith-server -- --live-roundtrip-smoke 2>&1)"
printf '%s\n' "$FIRST"

if [[ "$FIRST" != "$SECOND" ]]; then
  echo "LIVE_PACK_ROUNDTRIP status=error reason=nondeterministic" >&2
  exit 1
fi

if ! grep -Eq '^LIVE_PACK_ROUNDTRIP status=ok pack=copper:age placed=1 cost=1 site=1 treasury=1 save=1 reload=1 placement=1 identity=1 missing=1 readonly=1 mismatch=1 base=1 checksum=[0-9a-f]{16} content=blake3:[0-9a-f]{64}$' <<<"$FIRST"; then
  echo "LIVE_PACK_ROUNDTRIP status=error reason=marker" >&2
  exit 1
fi
