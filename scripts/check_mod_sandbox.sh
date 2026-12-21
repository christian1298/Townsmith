#!/usr/bin/env bash
# Validate the deny-by-default mod sandbox contract (docs/91).
#
# There is no sandbox runtime in v1. This gate only proves that the manifest
# and module validator accept a well-formed script pack and reject the fault
# corpus, that the host-import allow-list is empty, and that no WASM runtime
# dependency exists. It never executes a module.
#
# Usage:
#   scripts/check_mod_sandbox.sh            # text markers
#   scripts/check_mod_sandbox.sh --json     # one single-line JSON object
#   scripts/check_mod_sandbox.sh --self-test
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
cd "$ROOT"

JSON_MODE=0
SELF_TEST=0
REQUESTED_JSON=0
RUN_STATUS=0
SELF_TEST_TMP=""

usage() {
  echo "usage: check_mod_sandbox.sh [--json] | --self-test" >&2
}

json_error() {
  local reason="$1"
  local checks="${2:-}"
  if [ -n "$checks" ]; then
    printf '{"status":"failed","reason":"%s","checks":%s}\n' "$reason" "$checks"
  else
    printf '{"status":"failed","reason":"%s"}\n' "$reason"
  fi
}

fail_self() {
  echo "MOD_SANDBOX_SELF_TEST status=failed case=$1 reason=$2" >&2
  exit 1
}

assert_json_exact() {
  local name="$1"
  local file="$2"
  local expected="$3"
  if ! python3 - "$file" "$expected" <<'PY'
import json
import sys
from pathlib import Path

raw = Path(sys.argv[1]).read_bytes()
expected = sys.argv[2]
if not raw.endswith(b"\n") or b"\n" in raw[:-1] or b"\r" in raw:
    raise SystemExit("not one LF-terminated JSON line")
if raw.decode("utf-8") != expected + "\n":
    raise SystemExit("unexpected JSON object")
json.loads(raw)
PY
  then
    fail_self "$name" "bad-json"
  fi
}

self_test() {
  SELF_TEST_TMP="$(mktemp -d)"
  trap 'rm -rf "$SELF_TEST_TMP"' EXIT
  local tmp="$SELF_TEST_TMP"
  local ws="$tmp/ws"
  local bin="$tmp/bin"
  local script="$ws/scripts/check_mod_sandbox.sh"
  local out="$tmp/out"
  local err="$tmp/err"
  local cases=0
  local expected err_size

  mkdir -p "$bin" "$ws/scripts" "$ws/crates/core_city/src"
  cp "$SELF" "$script"
  chmod +x "$script"
  printf '19\n' > "$tmp/cargo_passed"

  cat > "$bin/cargo" <<'SH'
#!/usr/bin/env bash
set -u
base="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ -f "$base/cargo_fail" ]; then
  printf '%s\n' "simulated cargo failure"
  printf '%8000s\n' "" | tr ' ' 'x'
  exit 101
fi
passed="$(cat "$base/cargo_passed")"
printf 'test result: ok. %s passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s\n' "$passed"
SH
  chmod +x "$bin/cargo"

  reset_ws() {
    local allowlist="$1" lock="$2"
    if [ "$allowlist" = "ok" ]; then
      printf 'pub const ALLOWED_HOST_IMPORTS: [&str; 0] = [];\n' \
        > "$ws/crates/core_city/src/mod_sandbox.rs"
    else
      printf 'pub const ALLOWED_HOST_IMPORTS: [&str; 1] = ["host"];\n' \
        > "$ws/crates/core_city/src/mod_sandbox.rs"
    fi
    if [ "$lock" = "ok" ]; then
      printf '[[package]]\nname = "core_city"\n' > "$ws/Cargo.lock"
    else
      printf '[[package]]\nname = "core_city"\n\n[[package]]\nname = "wasmtime"\n' \
        > "$ws/Cargo.lock"
    fi
    rm -f "$tmp/cargo_fail"
    printf '19\n' > "$tmp/cargo_passed"
  }

  run_script() {
    if env PATH="$bin:$PATH" bash "$script" "$@" >"$out" 2>"$err"; then
      RUN_STATUS=0
    else
      RUN_STATUS=$?
    fi
  }

  expect_status() {
    local name="$1" want="$2"
    if [ "$RUN_STATUS" -ne "$want" ]; then
      fail_self "$name" "exit=$RUN_STATUS expected=$want"
    fi
  }

  expect_stderr_empty() {
    local name="$1"
    if [ -s "$err" ]; then
      fail_self "$name" "unexpected-stderr"
    fi
  }

  expect_stderr_line() {
    local name="$1" want="$2"
    if ! grep -qxF "$want" "$err"; then
      fail_self "$name" "missing-stderr-marker"
    fi
  }

  expect_line() {
    local name="$1" want="$2"
    if ! grep -qxF "$want" "$out"; then
      fail_self "$name" "missing-stdout-marker"
    fi
  }

  pass_case() {
    cases=$((cases + 1))
    printf 'MOD_SANDBOX_SELF_TEST case=%s status=ok\n' "$1"
  }

  # Default text success keeps both markers and the cargo chatter.
  reset_ws ok ok
  run_script
  expect_status text_success 0
  expect_line text_success "MOD_SANDBOX_RUNTIME runtime=none execution=disabled"
  expect_line text_success "MOD_SANDBOX status=ok checks=19 imports=0"
  expect_stderr_empty text_success
  pass_case text_success

  # JSON success: one deterministic line, no cargo chatter on stdout/stderr.
  run_script --json
  expect_status json_success 0
  expected='{"status":"ok","checks":19,"imports":0,"runtime":"none","execution":"disabled"}'
  assert_json_exact json_success "$out" "$expected"
  expect_stderr_empty json_success
  pass_case json_success

  cp "$out" "$tmp/success1.json"
  run_script --json
  expect_status json_repeat 0
  if ! cmp -s "$out" "$tmp/success1.json"; then
    fail_self json_repeat "non-deterministic-output"
  fi
  pass_case json_repeat

  # Too few tests: preserved text failure and JSON failure with checks.
  printf '18\n' > "$tmp/cargo_passed"
  run_script
  expect_status too_few_tests_text 1
  expect_stderr_line too_few_tests_text "MOD_SANDBOX status=failed checks=18 reason=too_few_tests"
  if grep -q '^MOD_SANDBOX_RUNTIME ' "$out"; then
    fail_self too_few_tests_text "unexpected-runtime-marker"
  fi
  pass_case too_few_tests_text

  run_script --json
  expect_status too_few_tests_json 1
  assert_json_exact too_few_tests_json "$out" \
    '{"status":"failed","reason":"too_few_tests","checks":18}'
  expect_stderr_empty too_few_tests_json
  pass_case too_few_tests_json

  # Non-empty host-import allow-list.
  reset_ws bad ok
  run_script
  expect_status import_allowlist_text 1
  expect_stderr_line import_allowlist_text "MOD_SANDBOX status=failed reason=import_allowlist_not_empty"
  pass_case import_allowlist_text

  run_script --json
  expect_status import_allowlist_json 1
  assert_json_exact import_allowlist_json "$out" \
    '{"status":"failed","reason":"import_allowlist_not_empty","checks":19}'
  expect_stderr_empty import_allowlist_json
  pass_case import_allowlist_json

  # WASM runtime dependency in Cargo.lock.
  reset_ws ok bad
  run_script
  expect_status wasm_runtime_text 1
  expect_stderr_line wasm_runtime_text "MOD_SANDBOX status=failed reason=wasm_runtime_dependency"
  pass_case wasm_runtime_text

  run_script --json
  expect_status wasm_runtime_json 1
  assert_json_exact wasm_runtime_json "$out" \
    '{"status":"failed","reason":"wasm_runtime_dependency","checks":19}'
  expect_stderr_empty wasm_runtime_json
  pass_case wasm_runtime_json

  # Cargo invocation failure: text keeps cargo's exit code; JSON reports a
  # bounded error object and only bounded stderr diagnostics.
  reset_ws ok ok
  : > "$tmp/cargo_fail"
  run_script
  expect_status cargo_failure_text 101
  if ! grep -q '^simulated cargo failure$' "$out"; then
    fail_self cargo_failure_text "missing-cargo-output"
  fi
  expect_stderr_empty cargo_failure_text
  pass_case cargo_failure_text

  run_script --json
  expect_status cargo_failure_json 1
  assert_json_exact cargo_failure_json "$out" \
    '{"status":"failed","reason":"cargo_test_failed"}'
  err_size="$(wc -c < "$err")"
  if [ "$err_size" -le 0 ] || [ "$err_size" -gt 6000 ]; then
    fail_self cargo_failure_json "stderr-not-bounded"
  fi
  if ! grep -q 'cargo test failed' "$err"; then
    fail_self cargo_failure_json "missing-stderr-diagnostic"
  fi
  pass_case cargo_failure_json

  # Argument errors: exit 2, bounded usage/error stderr; JSON errors when a
  # JSON request is recognizable.
  reset_ws ok ok
  run_script --bogus
  expect_status unknown_arg 2
  if [ -s "$out" ]; then fail_self unknown_arg "unexpected-stdout"; fi
  if ! grep -q '^usage: ' "$err"; then fail_self unknown_arg "missing-usage"; fi
  pass_case unknown_arg

  run_script stray
  expect_status stray_positional 2
  if [ -s "$out" ]; then fail_self stray_positional "unexpected-stdout"; fi
  if ! grep -q '^usage: ' "$err"; then fail_self stray_positional "missing-usage"; fi
  pass_case stray_positional

  run_script --json --json
  expect_status duplicate_json 2
  assert_json_exact duplicate_json "$out" \
    '{"status":"failed","reason":"invalid_arguments"}'
  if ! grep -q '^usage: ' "$err"; then fail_self duplicate_json "missing-usage"; fi
  pass_case duplicate_json

  run_script --json=yes
  expect_status json_value 2
  assert_json_exact json_value "$out" \
    '{"status":"failed","reason":"invalid_arguments"}'
  if ! grep -q '^usage: ' "$err"; then fail_self json_value "missing-usage"; fi
  pass_case json_value

  long_arg="--json=$(printf '%2000s' '' | tr ' ' 'x')"
  run_script "$long_arg"
  expect_status json_long_value 2
  assert_json_exact json_long_value "$out" \
    '{"status":"failed","reason":"invalid_arguments"}'
  err_size="$(wc -c < "$err")"
  if [ "$err_size" -le 0 ] || [ "$err_size" -gt 512 ]; then
    fail_self json_long_value "stderr-not-bounded"
  fi
  pass_case json_long_value

  run_script --json --bogus
  expect_status json_unknown_arg 2
  assert_json_exact json_unknown_arg "$out" \
    '{"status":"failed","reason":"invalid_arguments"}'
  if ! grep -q '^usage: ' "$err"; then fail_self json_unknown_arg "missing-usage"; fi
  pass_case json_unknown_arg

  run_script --json stray
  expect_status json_stray_positional 2
  assert_json_exact json_stray_positional "$out" \
    '{"status":"failed","reason":"invalid_arguments"}'
  if ! grep -q '^usage: ' "$err"; then fail_self json_stray_positional "missing-usage"; fi
  pass_case json_stray_positional

  printf 'MOD_SANDBOX_SELF_TEST cases=%s status=ok\n' "$cases"
  rm -rf "$tmp"
  trap - EXIT
}

if [ "$#" -eq 0 ]; then
  :
elif [ "$#" -eq 1 ] && [ "$1" = "--json" ]; then
  JSON_MODE=1
  REQUESTED_JSON=1
elif [ "$#" -eq 1 ] && [ "$1" = "--self-test" ]; then
  SELF_TEST=1
else
  for arg in "$@"; do
    case "$arg" in
      --json | --json=*)
        REQUESTED_JSON=1
        ;;
    esac
  done
  echo "check_mod_sandbox: invalid arguments" >&2
  usage
  if [ "$REQUESTED_JSON" -eq 1 ]; then
    json_error invalid_arguments
  fi
  exit 2
fi

if [ "$SELF_TEST" -eq 1 ]; then
  self_test
  exit 0
fi

LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT

if [ "$JSON_MODE" -eq 1 ]; then
  if ! cargo test -q -p core_city mod_sandbox -- --test-threads=1 >"$LOG" 2>&1; then
    if [ -s "$LOG" ]; then
      echo "check_mod_sandbox: cargo test failed (last 20 lines, truncated):" >&2
      tail -n 20 "$LOG" | cut -c1-240 >&2 || true
    fi
    json_error cargo_test_failed
    exit 1
  fi
else
  cargo test -q -p core_city mod_sandbox -- --test-threads=1 2>&1 | tee "$LOG"
fi

CHECKS="$(grep -E '^test result: ok\. [0-9]+ passed' "$LOG" 2>/dev/null \
  | grep -oE '[0-9]+ passed' | grep -oE '^[0-9]+' \
  | awk '{ total += $1 } END { print total + 0 }' || true)"
CHECKS="${CHECKS:-0}"

if [ "$CHECKS" -lt 19 ]; then
  if [ "$JSON_MODE" -eq 1 ]; then
    json_error too_few_tests "$CHECKS"
  else
    echo "MOD_SANDBOX status=failed checks=${CHECKS:-0} reason=too_few_tests" >&2
  fi
  exit 1
fi

# v1 deny-by-default posture: the host-import allow-list must stay empty.
if ! grep -qF 'pub const ALLOWED_HOST_IMPORTS: [&str; 0] = [];' \
  crates/core_city/src/mod_sandbox.rs; then
  if [ "$JSON_MODE" -eq 1 ]; then
    json_error import_allowlist_not_empty "$CHECKS"
  else
    echo "MOD_SANDBOX status=failed reason=import_allowlist_not_empty" >&2
  fi
  exit 1
fi

# No runtime may be pulled in: validation only, no execution, no downloads.
if grep -qE '^name = "(wasmtime|wasmtime-cli|wasmer|wasm3|wasmi)"$' Cargo.lock; then
  if [ "$JSON_MODE" -eq 1 ]; then
    json_error wasm_runtime_dependency "$CHECKS"
  else
    echo "MOD_SANDBOX status=failed reason=wasm_runtime_dependency" >&2
  fi
  exit 1
fi

if [ "$JSON_MODE" -eq 1 ]; then
  printf '{"status":"ok","checks":%s,"imports":0,"runtime":"none","execution":"disabled"}\n' "$CHECKS"
else
  echo "MOD_SANDBOX_RUNTIME runtime=none execution=disabled"
  echo "MOD_SANDBOX status=ok checks=${CHECKS} imports=0"
fi
