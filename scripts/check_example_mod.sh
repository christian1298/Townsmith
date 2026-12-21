#!/usr/bin/env bash
# Validate the clean-install data-only example mod (docs/91).
#
# Usage:
#   scripts/check_example_mod.sh            # text markers
#   scripts/check_example_mod.sh --json     # one single-line JSON object
#   scripts/check_example_mod.sh --self-test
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
  echo "usage: check_example_mod.sh [--json] | --self-test" >&2
}

json_error() {
  printf '{"status":"failed","reason":"%s"}\n' "$1"
}

fail_self() {
  echo "MOD_EXAMPLE_SELF_TEST status=failed case=$1 reason=$2" >&2
  exit 1
}

bounded_diag() {
  local label="$1"
  local file="${2:-}"
  printf 'check_example_mod: %s\n' "$label" >&2
  if [ -n "$file" ] && [ -s "$file" ]; then
    tail -n 19 "$file" 2>/dev/null | LC_ALL=C cut -c1-240 >&2 || true
  fi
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
  local minbin="$tmp/minbin"
  local nopy_bin="$tmp/nopy_bin"
  local badpy_bin="$tmp/badpy_bin"
  local sub_tmp="$tmp/tmpdir"
  local fixture="$tmp/fixture"
  local script="$ws/scripts/check_example_mod.sh"
  local out="$tmp/out"
  local err="$tmp/err"
  local cases=0
  local lines=""
  local max_len=""
  local long_arg=""
  local expected=""

  mkdir -p "$bin" "$minbin" "$nopy_bin" "$badpy_bin" "$sub_tmp" "$ws/scripts" \
    "$fixture/tutorial_town"
  cp "$SELF" "$script"
  chmod +x "$script"

  cat > "$fixture/tutorial_town/mod.json" <<'JSON'
{
  "format_version": 1,
  "id": "tutorial:town",
  "version": "0.1.0",
  "namespace": "tutorial",
  "provides": [],
  "requires": []
}
JSON
  cat > "$fixture/tutorial_town/materials.json" <<'JSON'
{
  "format_version": 1,
  "materials": [
    {
      "id": "tutorial:clay_brick",
      "name_key": "content.material.clay_brick",
      "category": "masonry",
      "density_kg_m3": 1700,
      "color": [0.66, 0.34, 0.24],
      "cost_per_litre": 0.11,
      "tags": ["masonry", "finish"],
      "draft": false
    }
  ]
}
JSON
  cat > "$fixture/tutorial_town/rooms.json" <<'JSON'
{
  "format_version": 1,
  "rooms": [
    {
      "id": "tutorial:kiln_room",
      "name_key": "content.room.kiln_room",
      "category": "work",
      "min_area_m2": 8.0,
      "required_tags": ["kiln"],
      "draft": false
    }
  ]
}
JSON
  cat > "$fixture/tutorial_town/props.json" <<'JSON'
{
  "format_version": 1,
  "props": [
    {
      "id": "tutorial:kiln",
      "name_key": "content.prop.kiln",
      "footprint_m": [1.2, 1.2],
      "height_m": 1.8,
      "cost": 240.0,
      "allowed_rooms": ["tutorial:kiln_room"],
      "tags": ["kiln", "heat"],
      "draft": false
    }
  ]
}
JSON

  cat > "$bin/cargo" <<'SH'
#!/usr/bin/env bash
set -u
base="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mode="ok"
if [ -f "$base/cargo_mode" ]; then
  IFS= read -r mode < "$base/cargo_mode"
fi
sub=""
for arg in "$@"; do
  case "$arg" in
    check | validate) sub="$arg" ;;
  esac
done
if [ "$mode" = "check_fail" ] && [ "$sub" = "check" ]; then
  printf 'simulated check failure\n'
  printf '%8000s\n' '' | tr ' ' 'x'
  exit 101
fi
if [ "$mode" = "validate_fail" ] && [ "$sub" = "validate" ]; then
  printf 'simulated validate failure\n'
  printf '%8000s\n' '' | tr ' ' 'x'
  exit 101
fi
case "$sub" in
  check)
    if [ "$mode" = "check_no_marker" ]; then
      printf 'CONTENT_CHECK status=failed packs=1\n'
    else
      printf 'cargo check chatter\nCONTENT_CHECK status=ok packs=1\n'
    fi
    ;;
  validate)
    if [ "$mode" = "validate_no_marker" ]; then
      printf 'CONTENT_VALIDATE status=failed packs=1\n'
    else
      printf 'cargo validate chatter\nCONTENT_VALIDATE status=ok packs=1\n'
    fi
    ;;
esac
exit 0
SH
  chmod +x "$bin/cargo"

  local tool=""
  for tool in bash basename dirname mktemp cp rm grep python3 tail cut; do
    ln -s "$(command -v "$tool")" "$minbin/$tool"
  done
  for tool in bash basename dirname mktemp cp rm grep tail cut; do
    ln -s "$(command -v "$tool")" "$nopy_bin/$tool"
  done
  ln -s "$bin/cargo" "$nopy_bin/cargo"
  cat > "$badpy_bin/python3" <<'SH'
#!/usr/bin/env bash
printf 'simulated python failure\n' >&2
exit 1
SH
  chmod +x "$badpy_bin/python3"

  reset_fixture() {
    local kind="${1:-ok}"
    rm -f "$tmp/cargo_mode"
    rm -rf "$ws/examples/mod"
    mkdir -p "$ws/examples"
    cp -R "$fixture" "$ws/examples/mod"
    if [ "$kind" != "ok" ]; then
      python3 - "$ws/examples/mod/tutorial_town" "$kind" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
kind = sys.argv[2]
if kind == "manifest":
    path = root / "mod.json"
    data = json.loads(path.read_text())
    data["id"] = "other:mod"
    path.write_text(json.dumps(data))
elif kind == "entries":
    path = root / "materials.json"
    data = json.loads(path.read_text())
    data["materials"][0]["id"] = "other:clay_brick"
    path.write_text(json.dumps(data))
elif kind == "rooms":
    path = root / "rooms.json"
    data = json.loads(path.read_text())
    data["rooms"][0]["id"] = "other:kiln_room"
    path.write_text(json.dumps(data))
elif kind == "props":
    path = root / "props.json"
    data = json.loads(path.read_text())
    data["props"][0]["allowed_rooms"] = ["tutorial:missing_room"]
    path.write_text(json.dumps(data))
else:
    raise SystemExit(f"unknown fixture kind {kind}")
PY
    fi
  }

  reset_case() {
    reset_fixture "${1:-ok}"
    rm -f "$tmp/cargo_mode"
  }

  set_cargo_mode() {
    printf '%s\n' "$1" > "$tmp/cargo_mode"
  }

  run_script() {
    if env PATH="$bin:$PATH" TMPDIR="$sub_tmp" bash "$script" "$@" >"$out" 2>"$err"; then
      RUN_STATUS=0
    else
      RUN_STATUS=$?
    fi
  }

  run_script_without_cargo() {
    if env PATH="$minbin" TMPDIR="$sub_tmp" bash "$script" "$@" >"$out" 2>"$err"; then
      RUN_STATUS=0
    else
      RUN_STATUS=$?
    fi
  }

  run_script_without_python() {
    if env PATH="$nopy_bin" TMPDIR="$sub_tmp" bash "$script" "$@" >"$out" 2>"$err"; then
      RUN_STATUS=0
    else
      RUN_STATUS=$?
    fi
  }

  run_script_with_bad_python() {
    if env PATH="$badpy_bin:$bin:$PATH" TMPDIR="$sub_tmp" bash "$script" "$@" >"$out" 2>"$err"; then
      RUN_STATUS=0
    else
      RUN_STATUS=$?
    fi
  }

  expect_status() {
    local name="$1"
    local want="$2"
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

  expect_stderr_nonempty() {
    local name="$1"
    if [ ! -s "$err" ]; then
      fail_self "$name" "missing-stderr"
    fi
  }

  expect_stderr_line() {
    local name="$1"
    local want="$2"
    if ! grep -qxF "$want" "$err"; then
      fail_self "$name" "missing-stderr-marker"
    fi
  }

  expect_line() {
    local name="$1"
    local want="$2"
    if ! grep -qxF "$want" "$out"; then
      fail_self "$name" "missing-stdout-marker"
    fi
  }

  expect_no_line() {
    local name="$1"
    local unwanted="$2"
    if grep -qF "$unwanted" "$out"; then
      fail_self "$name" "unexpected-stdout-line"
    fi
  }

  assert_bounded_stderr() {
    local name="$1"
    if [ ! -s "$err" ]; then
      fail_self "$name" "missing-stderr"
    fi
    lines="$(wc -l < "$err")"
    if [ "$lines" -lt 1 ] || [ "$lines" -gt 20 ]; then
      fail_self "$name" "stderr-lines=$lines"
    fi
    max_len="$(awk '{ if (length($0) > max) max = length($0) } END { print max + 0 }' "$err")"
    if [ "$max_len" -gt 240 ]; then
      fail_self "$name" "stderr-line-length=$max_len"
    fi
  }

  expect_json_error() {
    local name="$1"
    local reason="$2"
    assert_json_exact "$name" "$out" "{\"status\":\"failed\",\"reason\":\"$reason\"}"
  }

  pass_case() {
    cases=$((cases + 1))
    printf 'MOD_EXAMPLE_SELF_TEST case=%s status=ok\n' "$1"
  }

  # Default text success keeps both markers and cargo check chatter.
  reset_case ok
  run_script
  expect_status text_success 0
  expect_line text_success "cargo check chatter"
  expect_line text_success "CONTENT_CHECK status=ok packs=1"
  expect_line text_success "MOD_EXAMPLE status=ok entries=3 pack=tutorial:town"
  expect_no_line text_success "cargo validate chatter"
  expect_stderr_empty text_success
  pass_case text_success

  # JSON success: one deterministic line, no cargo chatter on stdout/stderr.
  run_script --json
  expect_status json_success 0
  expected='{"status":"ok","pack":"tutorial:town","entries":3,"packs":1}'
  assert_json_exact json_success "$out" "$expected"
  expect_stderr_empty json_success
  cp "$out" "$tmp/success1.json"
  pass_case json_success

  run_script --json
  expect_status json_repeat 0
  if ! cmp -s "$out" "$tmp/success1.json"; then
    fail_self json_repeat "non-deterministic-output"
  fi
  expect_stderr_empty json_repeat
  pass_case json_repeat

  # Content check failure (nonzero and missing marker).
  reset_case ok
  set_cargo_mode check_fail
  run_script --json
  expect_status content_check_failed 1
  expect_json_error content_check_failed content_check_failed
  assert_bounded_stderr content_check_failed
  pass_case content_check_failed

  reset_case ok
  set_cargo_mode check_no_marker
  run_script --json
  expect_status content_check_no_marker 1
  expect_json_error content_check_no_marker content_check_failed
  assert_bounded_stderr content_check_no_marker
  pass_case content_check_no_marker

  # Content validate failure (nonzero and missing marker).
  reset_case ok
  set_cargo_mode validate_fail
  run_script --json
  expect_status content_validate_failed 1
  expect_json_error content_validate_failed content_validate_failed
  assert_bounded_stderr content_validate_failed
  pass_case content_validate_failed

  reset_case ok
  set_cargo_mode validate_no_marker
  run_script --json
  expect_status content_validate_no_marker 1
  expect_json_error content_validate_no_marker content_validate_failed
  assert_bounded_stderr content_validate_no_marker
  pass_case content_validate_no_marker

  # Manifest / entries / rooms / props assertion failures.
  reset_fixture manifest
  run_script --json
  expect_status manifest_invalid 1
  expect_json_error manifest_invalid invalid_manifest
  assert_bounded_stderr manifest_invalid
  pass_case manifest_invalid

  reset_fixture entries
  run_script --json
  expect_status entries_invalid 1
  expect_json_error entries_invalid invalid_entries
  assert_bounded_stderr entries_invalid
  pass_case entries_invalid

  reset_fixture rooms
  run_script --json
  expect_status rooms_invalid 1
  expect_json_error rooms_invalid invalid_rooms
  assert_bounded_stderr rooms_invalid
  pass_case rooms_invalid

  reset_fixture props
  run_script --json
  expect_status props_invalid 1
  expect_json_error props_invalid invalid_props
  assert_bounded_stderr props_invalid
  pass_case props_invalid

  # Missing cargo binary.
  reset_case ok
  run_script_without_cargo --json
  expect_status cargo_unavailable 1
  expect_json_error cargo_unavailable cargo_unavailable
  assert_bounded_stderr cargo_unavailable
  pass_case cargo_unavailable

  # Missing python3 binary.
  reset_case ok
  run_script_without_python --json
  expect_status python_unavailable 1
  expect_json_error python_unavailable python_unavailable
  assert_bounded_stderr python_unavailable
  pass_case python_unavailable

  # Missing example mod input.
  reset_case ok
  rm -rf "$ws/examples/mod"
  run_script --json
  expect_status example_mod_missing 1
  expect_json_error example_mod_missing example_mod_missing
  assert_bounded_stderr example_mod_missing
  pass_case example_mod_missing

  # Unexpected Python validation failure.
  reset_case ok
  run_script_with_bad_python --json
  expect_status validation_failed 1
  expect_json_error validation_failed validation_failed
  assert_bounded_stderr validation_failed
  pass_case validation_failed

  # Preserved default-text failure still exits nonzero and prints no success marker.
  reset_fixture manifest
  run_script
  expect_status text_manifest_failure 1
  expect_stderr_nonempty text_manifest_failure
  expect_no_line text_manifest_failure "MOD_EXAMPLE status=ok"
  pass_case text_manifest_failure

  # Argument errors: exit 2, bounded stderr; JSON errors when a JSON request
  # is recognizable, empty stdout otherwise.
  reset_case ok
  run_script --bogus
  expect_status unknown_arg 2
  if [ -s "$out" ]; then fail_self unknown_arg "unexpected-stdout"; fi
  expect_stderr_line unknown_arg "check_example_mod: invalid arguments"
  expect_stderr_line unknown_arg "usage: check_example_mod.sh [--json] | --self-test"
  assert_bounded_stderr unknown_arg
  pass_case unknown_arg

  run_script stray
  expect_status stray_positional 2
  if [ -s "$out" ]; then fail_self stray_positional "unexpected-stdout"; fi
  assert_bounded_stderr stray_positional
  pass_case stray_positional

  run_script --json --json
  expect_status duplicate_json 2
  expect_json_error duplicate_json invalid_arguments
  expect_stderr_line duplicate_json "usage: check_example_mod.sh [--json] | --self-test"
  assert_bounded_stderr duplicate_json
  pass_case duplicate_json

  run_script --json=yes
  expect_status json_value 2
  expect_json_error json_value invalid_arguments
  assert_bounded_stderr json_value
  pass_case json_value

  long_arg="--json=$(printf '%2000s' '' | tr ' ' 'x')"
  run_script "$long_arg"
  expect_status json_long_value 2
  expect_json_error json_long_value invalid_arguments
  assert_bounded_stderr json_long_value
  pass_case json_long_value

  run_script --json --bogus
  expect_status json_unknown_arg 2
  expect_json_error json_unknown_arg invalid_arguments
  assert_bounded_stderr json_unknown_arg
  pass_case json_unknown_arg

  run_script --json stray
  expect_status json_stray_positional 2
  expect_json_error json_stray_positional invalid_arguments
  assert_bounded_stderr json_stray_positional
  pass_case json_stray_positional

  run_script --self-test extra
  expect_status self_test_extra 2
  if [ -s "$out" ]; then fail_self self_test_extra "unexpected-stdout"; fi
  assert_bounded_stderr self_test_extra
  pass_case self_test_extra

  printf 'MOD_EXAMPLE_SELF_TEST cases=%s status=ok\n' "$cases"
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
  echo "check_example_mod: invalid arguments" >&2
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

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [ "$JSON_MODE" -eq 0 ]; then
  cp -R examples/mod/. "$TMP/"

  OUTPUT="$(cargo run -q -p townsmith-content -- check "$TMP" 2>&1)"
  printf '%s\n' "$OUTPUT"
  grep -q '^CONTENT_CHECK status=ok packs=1' <<<"$OUTPUT"

  cargo run -q -p townsmith-content -- validate "$TMP" | tee "$TMP/validate.txt" >/dev/null
  grep -q '^CONTENT_VALIDATE status=ok packs=1' "$TMP/validate.txt"

  python3 - "$TMP" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1]) / "tutorial_town"
manifest = json.loads((root / "mod.json").read_text())
assert manifest["id"] == "tutorial:town", manifest.get("id")
entries = 0
for name in ("materials", "rooms", "props"):
    items = json.loads((root / f"{name}.json").read_text())[name]
    for item in items:
        assert item["id"].startswith("tutorial:"), item["id"]
        assert item["name_key"].startswith("content."), item["name_key"]
        entries += 1
rooms = {item["id"] for item in json.loads((root / "rooms.json").read_text())["rooms"]}
for prop in json.loads((root / "props.json").read_text())["props"]:
    assert set(prop["allowed_rooms"]) <= rooms, prop["allowed_rooms"]
print(f"MOD_EXAMPLE status=ok entries={entries} pack=tutorial:town")
PY
  exit 0
fi

if ! command -v cargo >/dev/null 2>&1; then
  bounded_diag "cargo not found"
  json_error cargo_unavailable
  exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
  bounded_diag "python3 not found"
  json_error python_unavailable
  exit 1
fi

if ! cp -R examples/mod/. "$TMP/" 2>"$TMP/copy.log"; then
  bounded_diag "copy failed" "$TMP/copy.log"
  json_error example_mod_missing
  exit 1
fi

CHECK_LOG="$TMP/.check.log"
if ! cargo run -q -p townsmith-content -- check "$TMP" >"$CHECK_LOG" 2>&1; then
  bounded_diag "content check failed" "$CHECK_LOG"
  json_error content_check_failed
  exit 1
fi
if ! grep -q '^CONTENT_CHECK status=ok packs=1' "$CHECK_LOG"; then
  bounded_diag "content check failed" "$CHECK_LOG"
  json_error content_check_failed
  exit 1
fi

VALIDATE_LOG="$TMP/.validate.log"
if ! cargo run -q -p townsmith-content -- validate "$TMP" >"$VALIDATE_LOG" 2>&1; then
  bounded_diag "content validate failed" "$VALIDATE_LOG"
  json_error content_validate_failed
  exit 1
fi
if ! grep -q '^CONTENT_VALIDATE status=ok packs=1' "$VALIDATE_LOG"; then
  bounded_diag "content validate failed" "$VALIDATE_LOG"
  json_error content_validate_failed
  exit 1
fi

RESULT="$TMP/.validation_result"
PY_LOG="$TMP/.python.log"
if ! python3 - "$TMP" "$RESULT" >"$PY_LOG" 2>&1 <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1]) / "tutorial_town"
result = Path(sys.argv[2])


def fail(reason):
    result.write_text(reason + "\n")
    raise SystemExit(1)


try:
    manifest = json.loads((root / "mod.json").read_text())
    assert manifest["id"] == "tutorial:town", manifest.get("id")
except Exception:
    fail("invalid_manifest")

entries = 0
try:
    materials = json.loads((root / "materials.json").read_text())["materials"]
    for item in materials:
        assert item["id"].startswith("tutorial:"), item["id"]
        assert item["name_key"].startswith("content."), item["name_key"]
    entries += len(materials)
except Exception:
    fail("invalid_entries")

try:
    room_items = json.loads((root / "rooms.json").read_text())["rooms"]
    for item in room_items:
        assert item["id"].startswith("tutorial:"), item["id"]
        assert item["name_key"].startswith("content."), item["name_key"]
    entries += len(room_items)
    rooms = {item["id"] for item in room_items}
except Exception:
    fail("invalid_rooms")

try:
    props = json.loads((root / "props.json").read_text())["props"]
    for item in props:
        assert item["id"].startswith("tutorial:"), item["id"]
        assert item["name_key"].startswith("content."), item["name_key"]
        assert set(item["allowed_rooms"]) <= rooms, item["allowed_rooms"]
    entries += len(props)
except Exception:
    fail("invalid_props")

result.write_text(f"{entries}\n")
PY
then
  reason=""
  if [ -s "$RESULT" ]; then
    IFS= read -r reason < "$RESULT" || true
  fi
  case "$reason" in
    invalid_manifest | invalid_entries | invalid_rooms | invalid_props)
      printf 'check_example_mod: validation failed (reason=%s)\n' "$reason" >&2
      ;;
    *)
      reason="validation_failed"
      bounded_diag "validation failed" "$PY_LOG"
      ;;
  esac
  json_error "$reason"
  exit 1
fi

ENTRIES=""
if [ -s "$RESULT" ]; then
  IFS= read -r ENTRIES < "$RESULT" || true
fi
case "$ENTRIES" in
  '' | *[!0-9]*)
    bounded_diag "validation result invalid" "$PY_LOG"
    json_error validation_failed
    exit 1
    ;;
esac

printf '{"status":"ok","pack":"tutorial:town","entries":%s,"packs":1}\n' "$ENTRIES"
