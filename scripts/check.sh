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

# Workflow/tooling self-tests: deterministic fixtures, fake Godot/cargo, no display.
bash "$ROOT/scripts/check_locale.sh" --self-test
bash "$ROOT/scripts/smoke_m0.sh" --self-test
bash "$ROOT/scripts/run_m0_smokes.sh" --self-test
bash "$ROOT/scripts/run_standalone_ui_smokes.sh" --self-test
bash "$ROOT/scripts/bench_core.sh" --self-test
bash "$ROOT/scripts/bench_godot.sh" --self-test
bash "$ROOT/scripts/frame_gate.sh" --self-test
bash "$ROOT/scripts/frame_probe.sh" --self-test
bash "$ROOT/scripts/package_build.sh" --self-test
bash "$ROOT/scripts/playtest_session.sh" --self-test
bash "$ROOT/scripts/full_playtest_session.sh" --self-test
bash "$ROOT/scripts/restore_drill.sh" --self-test

# Slowest of the group: compiles and runs the server save-migration test.
bash "$ROOT/scripts/check_save_migration.sh" --self-test

cargo fmt --manifest-path "$ROOT/Cargo.toml" --all --check
cargo clippy --manifest-path "$ROOT/Cargo.toml" --workspace --all-targets -- -D warnings
cargo test --manifest-path "$ROOT/Cargo.toml" --workspace
