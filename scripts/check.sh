#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

"$ROOT/scripts/check_locale.sh"
"$ROOT/scripts/check_content_schema.py"

# Tool self-tests: keep these in step with the ci.yml self-test steps.
bash "$ROOT/scripts/smoke_repo_tooling.sh"
python3 "$ROOT/scripts/compare_bench.py" --self-test
python3 "$ROOT/scripts/check_metropolis_gate.py" --self-test
bash "$ROOT/scripts/assemble_gate_result.sh" --self-test
python3 "$ROOT/scripts/summarize_playtest.py" --self-test
python3 "$ROOT/scripts/bench_city_loop_compare.py" --self-test

# Gate tooling self-tests: stdlib only, no Godot/display, no recorded result.
bash "$ROOT/scripts/check_metropolis_gate.sh" --self-test
python3 "$ROOT/scripts/metropolis_gate_summary.py" --self-test

cargo fmt --manifest-path "$ROOT/Cargo.toml" --all --check
cargo clippy --manifest-path "$ROOT/Cargo.toml" --workspace --all-targets -- -D warnings
cargo test --manifest-path "$ROOT/Cargo.toml" --workspace
