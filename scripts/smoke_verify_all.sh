#!/usr/bin/env bash
# Smoke the read-only save-chain integrity report (`--verify-all`).
#
#   ./scripts/smoke_verify_all.sh
#
# Builds a three-file rotation chain from the committed v1 fixture, then checks
# all three verdicts (ok, degraded, failed), the JSON report, the exit codes,
# and that a report never modifies a file. No network, no display, no sleeps.
# Output ends with VERIFY_ALL_SMOKE status=ok ok=1 degraded=1 failed=1 json=1.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIXTURE="$ROOT/benchmarks/saves/v1_base_only.json"

fail() {
	echo "smoke_verify_all: $1" >&2
	exit 2
}

[[ -f "$FIXTURE" ]] || fail "missing fixture: $FIXTURE"

if [[ -n "${TOWNSMITH_SERVER:-}" ]]; then
	SERVER="$TOWNSMITH_SERVER"
else
	SERVER=""
	for candidate in "$ROOT/target/release/townsmith-server" "$ROOT/target/debug/townsmith-server"; do
		if [[ -x "$candidate" ]]; then
			SERVER="$candidate"
			break
		fi
	done
fi
[[ -n "$SERVER" && -x "$SERVER" ]] || fail "no townsmith-server binary (set TOWNSMITH_SERVER)"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-verify-all-smoke.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

SAVE="$WORK/world.json"
cp "$FIXTURE" "$SAVE"
cp "$FIXTURE" "$SAVE.bak"
cp "$FIXTURE" "$SAVE.bak.1"

# Run once and capture status; every report must leave the bytes unchanged.
run_report() {
	local label="$1" want_rc="$2"
	shift 2
	local before after rc=0 out err
	before="$(sha256sum "$SAVE" "$SAVE.bak" "$SAVE.bak.1" | awk '{print $1}' | tr '\n' ' ')"
	out="$("$SERVER" --verify-all --save "$SAVE" "$@" 2>"$WORK/$label.err")" || rc=$?
	after="$(sha256sum "$SAVE" "$SAVE.bak" "$SAVE.bak.1" | awk '{print $1}' | tr '\n' ' ')"
	[[ "$rc" -eq "$want_rc" ]] || fail "$label: exit $rc, expected $want_rc"
	[[ "$before" == "$after" ]] || fail "$label: report modified a file"
	printf '%s' "$out"
}

echo "== ok =="
OUT="$(run_report ok 0)"
MARKER="$(grep '^SERVER_VERIFY_ALL status=' <<<"$OUT" || true)"
[[ "$MARKER" =~ ^SERVER_VERIFY_ALL\ status=ok\ files=3\ primary=ok\ newest=world\.json\ checksum=[0-9a-f]{64}$ ]] ||
	fail "ok marker mismatch: $MARKER"
[[ "$(grep -c '^SERVER_VERIFY_ALL status=' <<<"$OUT")" -eq 1 ]] || fail "ok: expected one marker"
[[ "$(grep -c '^SERVER_VERIFY_ALL_FILE ' <<<"$OUT")" -eq 3 ]] || fail "ok: expected three file lines"

echo "== json =="
JSON="$(run_report json 0 --json)"
python3 - "$JSON" <<'PY' || fail "json report mismatch"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "ok", doc
assert doc["files"] == 3, doc
assert doc["primary"] == "ok", doc
assert doc["newest"] == "world.json", doc
assert len(doc["checksum"]) == 64, doc
chain = doc["chain"]
assert len(chain) == 3, doc
assert chain[0]["generation"] == 0 and chain[0]["role"] == "primary", doc
assert chain[0]["verify"] == "ok", doc
assert all(len(entry["sha256"]) == 64 for entry in chain), doc
PY

echo "== degraded =="
printf 'corrupt primary' >"$SAVE"
OUT="$(run_report degraded 1)"
MARKER="$(grep '^SERVER_VERIFY_ALL status=' <<<"$OUT" || true)"
[[ "$MARKER" =~ ^SERVER_VERIFY_ALL\ status=degraded\ files=3\ primary=error\ newest=world\.json\.bak\ checksum=[0-9a-f]{64}$ ]] ||
	fail "degraded marker mismatch: $MARKER"

echo "== failed =="
printf 'corrupt' >"$SAVE"
printf 'corrupt' >"$SAVE.bak"
printf 'corrupt' >"$SAVE.bak.1"
OUT="$(run_report failed 2)"
MARKER="$(grep '^SERVER_VERIFY_ALL status=' <<<"$OUT" || true)"
[[ "$MARKER" =~ ^SERVER_VERIFY_ALL\ status=failed\ files=3\ primary=error\ newest=-\ checksum=-$ ]] ||
	fail "failed marker mismatch: $MARKER"

echo "== usage =="
RC=0
"$SERVER" --verify-all >"$WORK/usage.out" 2>"$WORK/usage.err" || RC=$?
[[ "$RC" -eq 3 ]] || fail "usage exit $RC, expected 3"
grep -q 'SERVER_VERIFY_ALL status=error code=verify_all.usage' "$WORK/usage.err" ||
	fail "usage marker missing"

echo "MARKER: $MARKER"
echo "VERIFY_ALL_SMOKE status=ok ok=1 degraded=1 failed=1 json=1"
