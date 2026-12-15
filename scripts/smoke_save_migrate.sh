#!/usr/bin/env bash
# Offline `townsmith-content save inspect|migrate` end-to-end smoke
# (docs/100 B-62, docs/101).
#
# The fixture is the committed older-shape v1 save
# `benchmarks/saves/migration_v1_min.json` with `economy.loans` stripped (the
# pre-loans economy shape). Today's loader defaults the absent list and the
# canonical writer emits `"loans": []`, so migration adds one default field and
# reports it as a diff while preserving the world checksum and every gameplay
# store. There is no separate migration registry in the server: `save migrate`
# goes through the same `ServerWorld::from_save_json`/`to_save_json_pretty`
# load-normalization pair the dedicated server uses.
#
# Deterministic, no network, no sleeps. The migrated output is loaded with
# `townsmith-server --verify-save` (same `ServerWorld` loader the server and
# Godot bridge use). Output ends with:
#   SAVE_MIGRATE status=ok checks=N inspect=1 migrate=1 diff=1 refuse=1 deterministic=1 load=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONTENT="$ROOT/target/debug/townsmith-content"
SERVER="$ROOT/target/debug/townsmith-server"
cargo build -q -p townsmith-content -p townsmith-server

TMP="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-save-migrate-smoke.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

IN="$TMP/older.json"
OUT="$TMP/migrated.json"
OUT2="$TMP/migrated-repeat.json"
CHECKS=0

fail() {
	echo "smoke_save_migrate: $*" >&2
	exit 1
}

# Derive the older save: the committed older-shape fixture minus the
# `economy.loans` field that predates it. Key order is preserved by Python's
# dict, and no clock or random value enters the document.
python3 - "$ROOT/benchmarks/saves/migration_v1_min.json" "$IN" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    doc = json.load(handle)
del doc["economy"]["loans"]
with open(sys.argv[2], "w", encoding="utf-8") as handle:
    json.dump(doc, handle, indent=2)
    handle.write("\n")
PY
IN_SHA="$(sha256sum "$IN" | cut -d' ' -f1)"

# --- 1. inspect the older input -------------------------------------------
INSPECT_JSON="$("$CONTENT" save inspect "$IN" --json)"
N="$(python3 - "$INSPECT_JSON" "$IN" "$IN_SHA" <<'PY'
import hashlib, json, os, sys
doc = json.loads(sys.argv[1])
path, sha = sys.argv[2], sys.argv[3]
checks = 0
def check(cond, label):
    global checks
    if not cond:
        raise SystemExit(f"inspect input mismatch at {label}: {doc}")
    checks += 1
check(doc["status"] == "ok", "status")
check(doc["file"] == path, "file")
check(doc["format_version"] == 1, "format_version")
check(doc["seed"] == 6075170416262728020, "seed")
check(doc["tick"] == 0, "tick")
check(doc["population"] == 3277, "population")
check(doc["employed"] == 1966, "employed")
check(doc["buildings"] == 131, "buildings")
check(doc["paused"] is False, "paused")
check(doc["content"] is None, "content")
check(doc["blocked"] is None, "blocked")
check(doc["checksum"] == "70a7cee6ef0af6ee", "checksum")
check(doc["migration_needed"] is True, "migration_needed")
check(doc["bytes"] == os.path.getsize(path), "bytes")
stores = {store["name"]: store for store in doc["stores"]}
check(len(doc["stores"]) == 8, "store count")
check(stores["economy"] == {"name": "economy", "present": True, "version": 1, "count": None}, "economy")
check(stores["roads"] == {"name": "roads", "present": True, "version": 1, "count": 0}, "roads")
check(stores["placements"] == {"name": "placements", "present": True, "version": 1, "count": 1}, "placements")
check(stores["construction"] == {"name": "construction", "present": True, "version": 1, "count": 1}, "construction")
check(stores["players"] == {"name": "players", "present": True, "version": 1, "count": 2}, "players")
check(stores["settlements"]["present"] is False, "settlements")
check(stores["activation"]["present"] is False, "activation")
check(stores["placement_edits"]["present"] is False, "placement_edits")
check(hashlib.sha256(open(path, "rb").read()).hexdigest() == sha, "input unchanged")
print(checks)
PY
)"
CHECKS=$((CHECKS + N))

# --- 2. migrate to a new output -------------------------------------------
MIGRATE_JSON="$("$CONTENT" save migrate "$IN" "$OUT" --json)"
N="$(python3 - "$MIGRATE_JSON" "$IN" "$OUT" "$IN_SHA" <<'PY'
import hashlib, json, os, sys
doc = json.loads(sys.argv[1])
source, out, source_sha = sys.argv[2], sys.argv[3], sys.argv[4]
checks = 0
def check(cond, label):
    global checks
    if not cond:
        raise SystemExit(f"migrate mismatch at {label}: {doc}")
    checks += 1
check(doc["status"] == "ok", "status")
check(doc["in"] == source, "in")
check(doc["out"] == out, "out")
check(doc["before_version"] == 1, "before_version")
check(doc["after_version"] == 1, "after_version")
check(doc["before_checksum"] == "70a7cee6ef0af6ee", "before_checksum")
check(doc["after_checksum"] == "70a7cee6ef0af6ee", "after_checksum")
check(doc["checksum_preserved"] is True, "checksum_preserved")
check(doc["bytes_in"] == os.path.getsize(source), "bytes_in")
check(doc["bytes_out"] == os.path.getsize(out), "bytes_out")
check(doc["changed"] is True, "changed")
check(doc["keys"] == ["economy"], "keys")
check(doc["changes"] == [{"path": "economy.loans", "kind": "added"}], "changes")
check(hashlib.sha256(open(source, "rb").read()).hexdigest() == source_sha, "input unchanged")
with open(out, encoding="utf-8") as handle:
    migrated = json.load(handle)
check(migrated["economy"]["loans"] == [], "defaulted loans")
check(migrated["placements"]["placements"][0]["id"] == 1, "placement preserved")
print(checks)
PY
)"
CHECKS=$((CHECKS + N))

# --- 3. inspect the migrated output ---------------------------------------
OUT_SHA="$(sha256sum "$OUT" | cut -d' ' -f1)"
INSPECT_OUT_JSON="$("$CONTENT" save inspect "$OUT" --json)"
N="$(python3 - "$INSPECT_OUT_JSON" "$OUT" <<'PY'
import json, os, sys
doc = json.loads(sys.argv[1])
path = sys.argv[2]
checks = 0
def check(cond, label):
    global checks
    if not cond:
        raise SystemExit(f"inspect output mismatch at {label}: {doc}")
    checks += 1
check(doc["status"] == "ok", "status")
check(doc["file"] == path, "file")
check(doc["format_version"] == 1, "format_version")
check(doc["tick"] == 0, "tick")
check(doc["population"] == 3277, "population")
check(doc["employed"] == 1966, "employed")
check(doc["buildings"] == 131, "buildings")
check(doc["paused"] is False, "paused")
check(doc["blocked"] is None, "blocked")
check(doc["checksum"] == "70a7cee6ef0af6ee", "checksum")
check(doc["migration_needed"] is False, "migration_needed")
check(doc["bytes"] == os.path.getsize(path), "bytes")
stores = {store["name"]: store for store in doc["stores"]}
check(stores["economy"]["count"] == 0, "economy count")
check(stores["placements"]["count"] == 1, "placements count")
check(stores["construction"]["count"] == 1, "construction count")
check(stores["players"]["count"] == 2, "players count")
check(stores["settlements"]["present"] is False, "settlements still absent")
print(checks)
PY
)"
CHECKS=$((CHECKS + N))

# --- 4. refusals: existing output and same path ----------------------------
set +e
EXIST_JSON="$("$CONTENT" save migrate "$IN" "$OUT" --json 2>&1)"
EXIST_RC=$?
SAME_JSON="$("$CONTENT" save migrate "$OUT" "$OUT" --json 2>&1)"
SAME_RC=$?
set -e
N="$(python3 - "$EXIST_JSON" "$EXIST_RC" "$SAME_JSON" "$SAME_RC" "$OUT" "$OUT_SHA" <<'PY'
import hashlib, json, sys
exist = json.loads(sys.argv[1])
exist_rc = int(sys.argv[2])
same = json.loads(sys.argv[3])
same_rc = int(sys.argv[4])
out, out_sha = sys.argv[5], sys.argv[6]
checks = 0
def check(cond, label):
    global checks
    if not cond:
        raise SystemExit(f"refusal mismatch at {label}: {exist} / {same}")
    checks += 1
check(exist_rc == 1, "existing exit code")
check(exist["status"] == "error", "existing status")
check(exist["code"] == "save.exists", "existing code")
check(same_rc == 1, "same-path exit code")
check(same["status"] == "error", "same-path status")
check(same["code"] == "save.same_path", "same-path code")
check(hashlib.sha256(open(out, "rb").read()).hexdigest() == out_sha, "output unchanged")
print(checks)
PY
)"
CHECKS=$((CHECKS + N))

# --- 5. load the migrated save through the server loader -------------------
set +e
VERIFY_OUT="$("$SERVER" --verify-save "$OUT" 2>&1)"
VERIFY_RC=$?
set -e
N="$(python3 - "$VERIFY_OUT" "$VERIFY_RC" "$OUT" <<'PY'
import os, sys
line = sys.argv[1].strip()
rc = int(sys.argv[2])
out = sys.argv[3]
checks = 0
def check(cond, label):
    global checks
    if not cond:
        raise SystemExit(f"verify load mismatch at {label}: {line!r} rc={rc}")
    checks += 1
check(rc == 0, "verify exit code")
fields = dict(token.split("=", 1) for token in line.split() if "=" in token)
check(line.startswith("SERVER_VERIFY status=ok "), "verify marker")
check(fields.get("version") == "1", "verify version")
check(fields.get("content") == "base", "verify content")
check(fields.get("placements") == "1", "verify placements")
check(fields.get("roads") == "0", "verify roads")
check(fields.get("citizens") == "3277", "verify citizens")
check(fields.get("buildings") == "131", "verify buildings")
check(fields.get("tick") == "0", "verify tick")
check(fields.get("checksum") == "70a7cee6ef0af6ee", "verify checksum")
check(fields.get("bytes") == str(os.path.getsize(out)), "verify bytes")
print(checks)
PY
)"
CHECKS=$((CHECKS + N))

# --- 6. deterministic repeat migration ------------------------------------
MIGRATE2_JSON="$("$CONTENT" save migrate "$IN" "$OUT2" --json)"
N="$(python3 - "$MIGRATE2_JSON" "$MIGRATE_JSON" <<'PY'
import json, sys
repeat = json.loads(sys.argv[1])
first = json.loads(sys.argv[2])
checks = 0
def check(cond, label):
    global checks
    if not cond:
        raise SystemExit(f"repeat mismatch at {label}: {repeat}")
    checks += 1
check(repeat["status"] == "ok", "status")
check(repeat["before_version"] == first["before_version"], "before_version")
check(repeat["after_version"] == first["after_version"], "after_version")
check(repeat["before_checksum"] == first["before_checksum"], "before_checksum")
check(repeat["after_checksum"] == first["after_checksum"], "after_checksum")
check(repeat["checksum_preserved"] is True, "checksum_preserved")
check(repeat["bytes_out"] == first["bytes_out"], "bytes_out")
check(repeat["changes"] == first["changes"], "changes")
print(checks)
PY
)"
CHECKS=$((CHECKS + N))
if ! cmp -s "$OUT" "$OUT2"; then
	fail "repeat migration output is not byte-identical"
fi
CHECKS=$((CHECKS + 1))

echo "SAVE_MIGRATE status=ok checks=$CHECKS inspect=1 migrate=1 diff=1 refuse=1 deterministic=1 load=1"
