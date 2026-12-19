#!/usr/bin/env bash
# Smoke the structured `--verify-all --json` report.
#
#   ./scripts/smoke_verify_all_json.sh
#
# Builds a three-file rotation chain from the committed v1 fixture, adds a file
# outside the 10-generation window, and checks the JSON report and exit codes
# for ok, degraded (corrupt and missing primary), failed, and usage errors.
# Every report must leave existing bytes untouched and repeated runs must print
# byte-identical JSON. No network, no display, no sleeps.
# Output ends with VERIFY_ALL_JSON_SMOKE status=ok ok=1 degraded=1 failed=1
# usage=1 deterministic=1 read_only=1.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIXTURE="$ROOT/benchmarks/saves/v1_base_only.json"

fail() {
	echo "smoke_verify_all_json: $1" >&2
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

WORK="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-verify-all-json.XXXXXX")"
OUTDIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-verify-all-json-out.XXXXXX")"
trap 'rm -rf "$WORK" "$OUTDIR"' EXIT

SAVE="$WORK/world.json"
cp "$FIXTURE" "$SAVE"
cp "$FIXTURE" "$SAVE.bak"
cp "$FIXTURE" "$SAVE.bak.1"
# Numbered backup outside the 10-generation server window: ignored and untouched.
cp "$FIXTURE" "$SAVE.bak.11"

snapshot() {
	local file
	(
		cd "$WORK"
		find . -maxdepth 1 -type f -name 'world.json*' -printf '%f\n' | sort
		for file in world.json world.json.bak world.json.bak.1 world.json.bak.11; do
			if [[ -f "$file" ]]; then
				sha256sum "$file"
			fi
		done
	) | sort
}

JSON=""
run_json() {
	local label="$1" want_rc="$2"
	shift 2
	local before after rc=0
	before="$(snapshot)"
	"$SERVER" "$@" >"$OUTDIR/out" 2>"$OUTDIR/err" || rc=$?
	after="$(snapshot)"
	[[ "$rc" -eq "$want_rc" ]] || fail "$label: exit $rc, expected $want_rc"
	[[ "$before" == "$after" ]] || fail "$label: report modified the chain or files"
	JSON="$(cat "$OUTDIR/out")"
}

echo "== ok =="
run_json ok 0 --verify-all --save "$SAVE" --json
[[ -s "$OUTDIR/out" && ! -s "$OUTDIR/err" ]] || fail "ok: expected one JSON object on stdout and no stderr"
OK_JSON="$JSON"
python3 - "$JSON" "$SAVE" "$SAVE.bak" "$SAVE.bak.1" <<'PY' || fail "ok JSON mismatch"
import hashlib, json, os, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "ok", doc
assert doc["files"] == 3 and doc["verified"] == 3 and doc["unverified"] == 0, doc
assert doc["primary"] == "ok", doc
assert doc["newest"] == "world.json", doc
chain = doc["chain"]
assert [e["role"] for e in chain] == ["primary", "backup", "backup.1"], chain
assert [e["generation"] for e in chain] == [0, 1, 2], chain
paths = sys.argv[2:]
assert doc["checksum"] == hashlib.sha256(open(paths[0], "rb").read()).hexdigest(), doc
for entry, path in zip(chain, paths):
    raw = open(path, "rb").read()
    assert entry["path"] == path, entry
    assert entry["bytes"] == len(raw), entry
    assert entry["sha256"] == hashlib.sha256(raw).hexdigest(), entry
    assert entry["verify"] == "ok", entry
    assert "error" not in entry, entry
PY

echo "== deterministic =="
run_json ok-repeat 0 --verify-all --save "$SAVE" --json
[[ "$JSON" == "$OK_JSON" ]] || fail "ok report is not byte-identical across runs"
[[ -s "$OUTDIR/out" && ! -s "$OUTDIR/err" ]] || fail "repeat: expected JSON stdout and empty stderr"

echo "== corrupt primary =="
printf 'corrupt primary' >"$SAVE"
run_json degraded 1 --verify-all --save "$SAVE" --json
[[ -s "$OUTDIR/out" && ! -s "$OUTDIR/err" ]] || fail "degraded: expected JSON stdout and empty stderr"
python3 - "$JSON" "$SAVE" "$SAVE.bak" <<'PY' || fail "degraded JSON mismatch"
import hashlib, json, sys
doc = json.loads(sys.argv[1])
corrupt_path, backup_path = sys.argv[2:]
assert doc["status"] == "degraded", doc
assert doc["files"] == 3 and doc["verified"] == 2 and doc["unverified"] == 1, doc
assert doc["primary"] == "error", doc
assert doc["newest"] == "world.json.bak", doc
assert doc["checksum"] == hashlib.sha256(open(backup_path, "rb").read()).hexdigest(), doc
primary = doc["chain"][0]
assert primary["role"] == "primary", primary
assert primary["bytes"] == len(b"corrupt primary"), primary
assert primary["sha256"] == hashlib.sha256(b"corrupt primary").hexdigest(), primary
assert primary["verify"] == "save.invalid_json", primary
assert 0 < len(primary["error"]) <= 512, primary
secondary = doc["chain"][1]
assert secondary["role"] == "backup" and secondary["verify"] == "ok", secondary
assert "error" not in secondary, secondary
PY

echo "== missing primary =="
rm "$SAVE"
run_json missing-primary 1 --verify-all --save "$SAVE" --json
python3 - "$JSON" <<'PY' || fail "missing-primary JSON mismatch"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "degraded", doc
assert doc["files"] == 2 and doc["verified"] == 2 and doc["unverified"] == 0, doc
assert doc["primary"] == "error", doc
assert doc["newest"] == "world.json.bak", doc
chain = doc["chain"]
assert [e["role"] for e in chain] == ["backup", "backup.1"], chain
assert [e["generation"] for e in chain] == [0, 1], chain
assert all(e["verify"] == "ok" for e in chain), chain
PY

echo "== failed =="
printf 'corrupt' >"$SAVE.bak"
printf 'corrupt' >"$SAVE.bak.1"
run_json failed 2 --verify-all --save "$SAVE" --json
python3 - "$JSON" <<'PY' || fail "failed JSON mismatch"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "failed", doc
assert doc["files"] == 2 and doc["verified"] == 0 and doc["unverified"] == 2, doc
assert doc["primary"] == "error", doc
assert doc["newest"] == "-" and doc["checksum"] == "-", doc
for entry in doc["chain"]:
    assert entry["verify"] == "save.invalid_json", entry
    assert 0 < len(entry["error"]) <= 512, entry
PY

echo "== empty =="
rm "$SAVE.bak" "$SAVE.bak.1" "$SAVE.bak.11"
run_json empty 2 --verify-all --save "$SAVE" --json
python3 - "$JSON" <<'PY' || fail "empty-chain JSON mismatch"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "failed", doc
assert doc["files"] == 0 and doc["verified"] == 0 and doc["unverified"] == 0, doc
assert doc["primary"] == "error", doc
assert doc["newest"] == "-" and doc["checksum"] == "-", doc
assert doc["chain"] == [], doc
PY

echo "== usage =="
RC=0
"$SERVER" --verify-all --json >"$OUTDIR/out" 2>"$OUTDIR/err" || RC=$?
[[ "$RC" -eq 3 ]] || fail "usage exit $RC, expected 3"
grep -q 'SERVER_VERIFY_ALL status=error code=verify_all.usage' "$OUTDIR/err" ||
	fail "usage stderr marker missing"
python3 - "$OUTDIR/out" <<'PY' || fail "usage JSON mismatch"
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["status"] == "error", doc
assert doc["code"] == "verify_all.usage", doc
assert 0 < len(doc["error"]) <= 512, doc
assert "--save PATH is required" in doc["error"], doc
PY

RC=0
"$SERVER" --verify-all --save "$SAVE" --json --bogus >"$OUTDIR/out" 2>"$OUTDIR/err" || RC=$?
[[ "$RC" -eq 3 ]] || fail "bad flag exit $RC, expected 3"
grep -q 'SERVER_VERIFY_ALL status=error code=verify_all.usage' "$OUTDIR/err" ||
	fail "bad flag stderr marker missing"
python3 - "$OUTDIR/out" <<'PY' || fail "bad flag JSON mismatch"
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["status"] == "error" and doc["code"] == "verify_all.usage", doc
assert "unexpected argument" in doc["error"], doc
PY

echo "== text unchanged =="
cp "$FIXTURE" "$SAVE"
cp "$FIXTURE" "$SAVE.bak"
cp "$FIXTURE" "$SAVE.bak.1"
RC=0
"$SERVER" --verify-all --save "$SAVE" >"$OUTDIR/out" 2>"$OUTDIR/err" || RC=$?
[[ "$RC" -eq 0 ]] || fail "text exit $RC, expected 0"
[[ "$(grep -c '^SERVER_VERIFY_ALL_FILE ' "$OUTDIR/out")" -eq 3 ]] || fail "text per-file markers changed"
[[ "$(grep -c '^SERVER_VERIFY_ALL status=ok files=3 primary=ok newest=world.json checksum=[0-9a-f]\{64\}$' "$OUTDIR/out")" -eq 1 ]] ||
	fail "text marker changed"

echo "VERIFY_ALL_JSON_SMOKE status=ok ok=1 degraded=1 failed=1 usage=1 deterministic=1 read_only=1"
