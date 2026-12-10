#!/usr/bin/env bash
# Validate the deny-by-default mod sandbox contract (docs/91).
#
# There is no sandbox runtime in v1. This gate only proves that the manifest
# and module validator accept a well-formed script pack and reject the fault
# corpus, that the host-import allow-list is empty, and that no WASM runtime
# dependency exists. It never executes a module.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT

cargo test -q -p core_city mod_sandbox -- --test-threads=1 2>&1 | tee "$LOG"

CHECKS="$(grep -E '^test result: ok\. [0-9]+ passed' "$LOG" \
  | grep -oE '[0-9]+ passed' | grep -oE '^[0-9]+' \
  | awk '{ total += $1 } END { print total + 0 }')"

if [ "${CHECKS:-0}" -lt 19 ]; then
  echo "MOD_SANDBOX status=failed checks=${CHECKS:-0} reason=too_few_tests" >&2
  exit 1
fi

# v1 deny-by-default posture: the host-import allow-list must stay empty.
grep -qF 'pub const ALLOWED_HOST_IMPORTS: [&str; 0] = [];' \
  crates/core_city/src/mod_sandbox.rs || {
  echo "MOD_SANDBOX status=failed reason=import_allowlist_not_empty" >&2
  exit 1
}

# No runtime may be pulled in: validation only, no execution, no downloads.
if grep -qE '^name = "(wasmtime|wasmtime-cli|wasmer|wasm3|wasmi)"$' Cargo.lock; then
  echo "MOD_SANDBOX status=failed reason=wasm_runtime_dependency" >&2
  exit 1
fi

echo "MOD_SANDBOX_RUNTIME runtime=none execution=disabled"
echo "MOD_SANDBOX status=ok checks=${CHECKS} imports=0"
