#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${BENCH_OUT_DIR:-$ROOT/benchmarks/results}"
BASELINE="$ROOT/benchmarks/baselines/phase3_city_loop.json"
OUT="$OUT_DIR/phase3_city_loop_matrix.json"
mkdir -p "$OUT_DIR"

cargo build --manifest-path "$ROOT/Cargo.toml" --release -p townsmith-bench --bin city_loop >/dev/null
"$ROOT/target/release/city_loop" --matrix > "$OUT"
python3 "$ROOT/scripts/bench_city_loop_compare.py" "$BASELINE" "$OUT"
