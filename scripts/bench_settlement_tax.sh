#!/usr/bin/env bash
# Deterministic mid city-loop settlement-tax matrix.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/target/release/city_loop"
cargo build --release -q -p townsmith-bench --bin city_loop
run() { "$BIN" --scenario mid --days 30 "$@" 2>/tmp/opencode/tax_marker.$$; }
A="$(run)"; B="$(run)"; T="$(run --settlement-tax 5)"; U="$(run --settlement-tax 5)"
[[ "$A" == "$B" ]] || { echo "untaxed runs differ" >&2; exit 1; }
[[ "$T" == "$U" ]] || { echo "taxed runs differ" >&2; exit 1; }
grep -q '"checksum": "623f39c61b71b68a"' <<<"$A" || { echo "untaxed checksum moved" >&2; exit 1; }
grep -q '"checksum": "10a0dcf9a4f34eb2"' <<<"$T" || { echo "taxed checksum moved" >&2; exit 1; }
grep -q '"settlement_tax_collected": 12901.0' <<<"$T" || { echo "collected moved" >&2; exit 1; }
MARKER="$(cat /tmp/opencode/tax_marker.$$)"
[[ "$MARKER" == "SETTLEMENT_TAX rate=5 collected=12901.00 balance=13523.99 status=ok" ]] || { echo "marker: $MARKER" >&2; exit 1; }
echo "SETTLEMENT_TAX_BENCH status=ok rate=5 collected=12901.0 checksum=10a0dcf9a4f34eb2"
