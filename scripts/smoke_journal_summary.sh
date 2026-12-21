#!/usr/bin/env bash
# Smoke the read-only `--journal-summary --journal-dir DIR [--json]` mode.
#
#   ./scripts/smoke_journal_summary.sh
#
# Builds deterministic journal fixtures (header-only, mixed accepted/rejected
# entries, retention floor, truncated, corrupt, future-version, oversized,
# empty, malformed, missing) and checks markers, JSON shape/key order, exit
# codes, byte/mtime/directory read-only behavior, usage errors, and that the
# existing `--journal-check` surface is unchanged. No network, display, or
# wall-clock sleeps. Output ends with JOURNAL_SUMMARY_SMOKE status=ok ...
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() {
	echo "smoke_journal_summary: $1" >&2
	exit 2
}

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

WORK="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-journal-summary.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# Deterministic journal fixtures: canonical header/entry/retention/close frames
# share the runtime framing and core journal chain rules.
python3 - "$WORK" <<'PY'
import os
import struct
import sys

root = sys.argv[1]
OFFSET = 0xCBF29CE484222325
PRIME = 0x100000001B3
MASK = (1 << 64) - 1


def fnv(h, data):
    for byte in data:
        h = ((h ^ byte) * PRIME) & MASK
    return h


def fnv_u64(h, value):
    return fnv(h, struct.pack("<Q", value))


def fnv_str(h, text):
    raw = text.encode()
    return fnv(fnv_u64(h, len(raw)), raw)


def record(body):
    checksum = fnv(OFFSET, body)
    return struct.pack("<IQ", len(body), checksum) + body


def header_chain(epoch):
    out = bytearray()
    for lane in range(4):
        h = (OFFSET ^ (((lane + 1) * PRIME) & MASK)) & MASK
        h = fnv(h, b"townsmith.journal.header.v1")
        h = fnv_u64(h, epoch)
        h = fnv(h, bytes([lane]))
        out += struct.pack("<Q", h)
    return bytes(out)


def header_body(journal_id=0x1234, epoch=1, seed=7, schema=1, identity="base",
                first_tick=0, created_at=0, max_entries=100000):
    body = bytearray(struct.pack("<BHH", 1, 1, 1))
    body += struct.pack("<QQQ", journal_id, epoch, seed)
    body += struct.pack("<H", schema)
    raw = identity.encode()
    body += struct.pack("<I", len(raw)) + raw
    body += struct.pack("<QQBQ", first_tick, created_at, 0, max_entries)
    return bytes(body)


def chain_entry(prev, seq, tick, player_id, role, tag, command, accepted, result):
    out = bytearray()
    for lane in range(4):
        h = (OFFSET ^ (((lane + 1) * PRIME) & MASK)) & MASK
        h = fnv(h, b"townsmith.journal.entry.v1")
        h = fnv(h, prev)
        h = fnv(h, bytes([lane]))
        h = fnv_u64(h, seq)
        h = fnv_u64(h, tick)
        h = fnv_u64(h, player_id)
        h = fnv_str(h, role)
        h = fnv_str(h, tag)
        h = fnv_u64(h, command)
        h = fnv(h, bytes([1 if accepted else 0]))
        h = fnv_str(h, result)
        out += struct.pack("<Q", h)
    return bytes(out)


def entry_record(prev, seq, tick, accepted):
    chain = chain_entry(prev, seq, tick, 9, "mayor", "place_blueprint",
                        tick * 31 + 1, accepted,
                        "ok" if accepted else "role.forbidden")
    body = bytearray(struct.pack("<BQQQ", 2, seq, tick, 9))
    for text in ("mayor", "place_blueprint"):
        raw = text.encode()
        body += struct.pack("<I", len(raw)) + raw
    body += struct.pack("<QB", tick * 31 + 1, 1 if accepted else 0)
    result = ("ok" if accepted else "role.forbidden").encode()
    body += struct.pack("<I", len(result)) + result
    body += chain
    return record(bytes(body)), chain


def retention_record(floor, next_seq, epoch):
    return record(struct.pack("<BQQ", 4, floor, next_seq) + header_chain(epoch))


CLOSE = record(bytes([5]))


def write(name, data):
    path = os.path.join(root, name)
    os.makedirs(path, exist_ok=True)
    with open(os.path.join(path, "world.journal"), "wb") as handle:
        handle.write(data)


header = record(header_body())
write("header-only", header + CLOSE)

hchain = header_chain(1)
entries = bytearray(header)
chain = hchain
for seq, tick, accepted in [(1, 1, True), (2, 2, False), (3, 3, True)]:
    frame, chain = entry_record(chain, seq, tick, accepted)
    entries += frame
entries += CLOSE
write("entries", bytes(entries))

# Explicit retained floor 2 with retained seq 3..4; assigned total 4, retained 2.
floor_bytes = bytearray(header)
floor_bytes += retention_record(2, 5, 1)
chain = hchain
for seq, tick, accepted in [(3, 10, True), (4, 11, False)]:
    frame, chain = entry_record(chain, seq, tick, accepted)
    floor_bytes += frame
floor_bytes += CLOSE
write("floor", bytes(floor_bytes))

write("truncated", bytes(entries[:-3]))
corrupt = bytearray(entries)
corrupt[-1] ^= 0xFF
write("corrupt", bytes(corrupt))

# Future runtime format version with a valid frame checksum.
future = bytearray(header + CLOSE)
body_len = struct.unpack("<I", future[0:4])[0]
body_start = 12
future[body_start + 1:body_start + 3] = struct.pack("<H", 2)
future[4:12] = struct.pack("<Q", fnv(OFFSET, bytes(future[body_start:body_start + body_len])))
write("future", bytes(future))

write("empty", b"")
write("malformed", b"garbage header bytes")
write("missing", b"")
os.remove(os.path.join(root, "missing", "world.journal"))

oversized = os.path.join(root, "oversized")
os.makedirs(oversized, exist_ok=True)
with open(os.path.join(oversized, "world.journal"), "wb") as handle:
    os.ftruncate(handle.fileno(), 256 * 1024 * 1024 + 1)
PY

snap_dir() {
	python3 - "$1" <<'PY'
import hashlib
import os
import sys

root = sys.argv[1]
rows = []
for name in sorted(os.listdir(root)):
    path = os.path.join(root, name)
    st = os.stat(path)
    with open(path, "rb") as handle:
        digest = hashlib.sha256(handle.read()).hexdigest()
    rows.append(f"{name}|{st.st_size}|{st.st_mtime_ns}|{st.st_ctime_ns}|{digest}")
print("\n".join(rows))
PY
}

run_ok() {
	local label="$1"
	shift
	local out err rc=0
	out="$WORK/$label.out"
	err="$WORK/$label.err"
	"$SERVER" "$@" >"$out" 2>"$err" || rc=$?
	[[ "$rc" -eq 0 ]] || fail "$label: exit $rc, stderr: $(cat "$err")"
	[[ ! -s "$err" ]] || fail "$label: unexpected stderr: $(cat "$err")"
	cat "$out"
}

expect_error() {
	local label="$1" want_code="$2"
	shift 2
	local out="$WORK/$label.out" err="$WORK/$label.err" rc=0
	"$SERVER" "$@" >"$out" 2>"$err" || rc=$?
	[[ "$rc" -eq 2 ]] || fail "$label: exit $rc, expected 2 (stderr: $(cat "$err"))"
	[[ ! -s "$out" ]] || fail "$label: error wrote stdout: $(cat "$out")"
	grep -q "SERVER_JOURNAL_SUMMARY status=error code=$want_code error=" "$err" ||
		fail "$label: missing error code $want_code: $(cat "$err")"
}

expect_journal_text_error() {
	local label="$1" want_code="$2"
	shift 2
	local out="$WORK/$label.out" err="$WORK/$label.err" rc=0
	"$SERVER" "$@" >"$out" 2>"$err" || rc=$?
	[[ "$rc" -eq 2 ]] || fail "$label: exit $rc, expected 2 (stderr: $(cat "$err"))"
	[[ ! -s "$out" ]] || fail "$label: error wrote stdout: $(cat "$out")"
	grep -q "SERVER_JOURNAL status=error code=$want_code error=" "$err" ||
		fail "$label: missing error code $want_code: $(cat "$err")"
}

expect_journal_json_error() {
	local label="$1" want_code="$2"
	shift 2
	local out="$WORK/$label.out" err="$WORK/$label.err" rc=0
	"$SERVER" "$@" >"$out" 2>"$err" || rc=$?
	[[ "$rc" -eq 2 ]] || fail "$label: exit $rc, expected 2 (stderr: $(cat "$err"))"
	grep -q "SERVER_JOURNAL status=error code=$want_code error=" "$err" ||
		fail "$label: missing error code $want_code: $(cat "$err")"
	[[ "$(wc -l <"$out")" -eq 1 ]] || fail "$label: stdout must be one JSON line: $(cat "$out")"
	python3 - "$out" "$want_code" <<'PY' || fail "$label: invalid JSON error object"
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    doc = json.load(handle)
assert list(doc.keys()) == ["status", "code", "error"], list(doc.keys())
assert doc["status"] == "error" and doc["code"] == sys.argv[2], doc
text = doc["error"]
assert isinstance(text, str) and 0 < len(text) <= 512, len(text)
PY
}

echo "== read-only snapshots =="
for name in header-only entries floor truncated corrupt future empty malformed missing oversized; do
	eval "BEFORE_${name//-/_}=\"\$(snap_dir \"\$WORK/$name\")\""
done

echo "== header-only =="
OUT="$(run_ok header --journal-summary --journal-dir "$WORK/header-only")"
MARKER="$(printf '%s\n' "$OUT")"
[[ "$MARKER" =~ ^SERVER_JOURNAL_SUMMARY\ status=ok\ path=.*\ bytes=[0-9]+\ journal_id=4660\ epoch=1\ world_seed=7\ schema_version=1\ content_identity=base\ first_tick=0\ created_at_unix=0\ payload_mode=hash\ max_entries=100000\ retention_days=-\ entries=0\ first_seq=-\ last_seq=-\ accepted=0\ rejected=0\ last_entry_seq=-\ last_entry_tick=-\ last_entry_kind=-\ last_record_kind=close\ floor_seq=-\ next_seq=1\ dropped=0\ checksum=[0-9a-f]{16}\ recovery=journal\.clean\ closed=1$ ]] ||
	fail "header-only marker mismatch: $MARKER"
JSON_A="$(run_ok header-json --journal-summary --journal-dir "$WORK/header-only" --json)"
JSON_B="$(run_ok header-json2 --journal-summary --journal-dir "$WORK/header-only" --json)"
[[ "$JSON_A" == "$JSON_B" ]] || fail "header-only JSON is not deterministic"
[[ "$(printf '%s\n' "$JSON_A" | wc -l)" -eq 1 ]] || fail "JSON must be one line/object"
python3 - "$JSON_A" <<'PY' || fail "header-only JSON mismatch"
import json, sys
doc = json.loads(sys.argv[1])
keys = list(doc.keys())
expected = [
    "status", "path", "bytes", "journal_id", "epoch", "world_seed",
    "schema_version", "content_identity", "first_tick", "created_at_unix",
    "payload_mode", "max_entries", "retention_days", "entries", "first_seq",
    "last_seq", "accepted", "rejected", "last_entry_seq", "last_entry_tick",
    "last_entry_kind", "last_record_kind", "floor_seq", "next_seq", "dropped",
    "checksum", "recovery", "closed",
]
assert keys == expected, keys
assert doc["status"] == "ok" and doc["entries"] == 0, doc
assert doc["first_seq"] is None and doc["last_seq"] is None, doc
assert doc["accepted"] == 0 and doc["rejected"] == 0, doc
assert doc["last_entry_seq"] is None and doc["last_entry_tick"] is None, doc
assert doc["last_entry_kind"] is None and doc["last_record_kind"] == "close", doc
assert doc["floor_seq"] is None and doc["retention_days"] is None, doc
assert doc["next_seq"] == 1 and doc["dropped"] == 0, doc
assert doc["recovery"] == "journal.clean" and doc["closed"] is True, doc
assert len(doc["checksum"]) == 16 and doc["closed"] is True, doc
PY
[[ "$(snap_dir "$WORK/header-only")" == "$BEFORE_header_only" ]] || fail "header-only summary modified files"

echo "== mixed entries =="
OUT="$(run_ok entries --journal-summary --journal-dir "$WORK/entries")"
grep -q 'entries=3 first_seq=1 last_seq=3 accepted=2 rejected=1 last_entry_seq=3 last_entry_tick=3 last_entry_kind=accepted last_record_kind=close floor_seq=- next_seq=4 dropped=0' <<<"$OUT" ||
	fail "entries marker mismatch: $OUT"
[[ "$OUT" == *"recovery=journal.clean closed=1" ]] || fail "entries close/recovery mismatch: $OUT"
ENTRIES_JSON="$(run_ok entries-json --journal-summary --journal-dir "$WORK/entries" --json)"
python3 - "$ENTRIES_JSON" <<'PY' || fail "entries JSON mismatch"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["entries"] == 3, doc
assert doc["first_seq"] == 1 and doc["last_seq"] == 3, doc
assert doc["accepted"] == 2 and doc["rejected"] == 1, doc
assert doc["last_entry_seq"] == 3 and doc["last_entry_tick"] == 3, doc
assert doc["last_entry_kind"] == "accepted", doc
assert doc["last_record_kind"] == "close", doc
assert doc["floor_seq"] is None and doc["next_seq"] == 4 and doc["dropped"] == 0, doc
assert doc["closed"] is True and doc["recovery"] == "journal.clean", doc
PY
[[ "$(snap_dir "$WORK/entries")" == "$BEFORE_entries" ]] || fail "entries summary modified files"

echo "== retention floor =="
OUT="$(run_ok floor --journal-summary --journal-dir "$WORK/floor")"
grep -q 'entries=2 first_seq=3 last_seq=4 accepted=1 rejected=1 last_entry_seq=4 last_entry_tick=11 last_entry_kind=rejected last_record_kind=close floor_seq=2 next_seq=5 dropped=2' <<<"$OUT" ||
	fail "floor marker mismatch: $OUT"
FLOOR_JSON="$(run_ok floor-json --journal-summary --journal-dir "$WORK/floor" --json)"
python3 - "$FLOOR_JSON" <<'PY' || fail "floor JSON mismatch"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["entries"] == 2, doc
assert doc["first_seq"] == 3 and doc["last_seq"] == 4, doc
assert doc["accepted"] == 1 and doc["rejected"] == 1, doc
assert doc["last_entry_tick"] == 11 and doc["last_entry_kind"] == "rejected", doc
assert doc["floor_seq"] == 2 and doc["next_seq"] == 5 and doc["dropped"] == 2, doc
PY
[[ "$(snap_dir "$WORK/floor")" == "$BEFORE_floor" ]] || fail "floor summary modified files"

echo "== failure cases =="
expect_error missing journal.missing --journal-summary --journal-dir "$WORK/missing"
[[ ! -e "$WORK/missing/world.journal" ]] || fail "missing summary created a journal"
expect_error empty journal.header_incomplete --journal-summary --journal-dir "$WORK/empty"
expect_error malformed journal.header_invalid --journal-summary --journal-dir "$WORK/malformed"
expect_error corrupt journal.checksum_mismatch --journal-summary --journal-dir "$WORK/corrupt"
expect_error corrupt-json journal.checksum_mismatch --journal-summary --journal-dir "$WORK/corrupt" --json
expect_error truncated journal.truncated --journal-summary --journal-dir "$WORK/truncated"
expect_error truncated-json journal.truncated --journal-summary --journal-dir "$WORK/truncated" --json
expect_error future journal.unsupported_version --journal-summary --journal-dir "$WORK/future"
expect_error oversized journal.file_too_large --journal-summary --journal-dir "$WORK/oversized"

for name in truncated corrupt future empty malformed missing oversized; do
	after_var="AFTER_${name//-/_}"
	eval "$after_var=\"\$(snap_dir \"\$WORK/$name\")\""
	before_var="BEFORE_${name//-/_}"
	eval "before=\"\$$before_var\""
	eval "after=\"\$$after_var\""
	[[ "$before" == "$after" ]] || fail "$name failure path modified files"
done

echo "== existing journal-check unchanged =="
CHECK="$(run_ok check --journal-check --journal-dir "$WORK/entries")"
[[ "$CHECK" == "SERVER_JOURNAL status=ok entries=3 next_seq=4" ]] || fail "check marker changed: $CHECK"
CHECK_TRUNC="$(run_ok check-truncated --journal-check --journal-dir "$WORK/truncated")"
[[ "$CHECK_TRUNC" == "SERVER_JOURNAL status=ok entries=3 next_seq=4" ]] || fail "check truncated marker changed: $CHECK_TRUNC"
[[ "$(snap_dir "$WORK/truncated")" == "$BEFORE_truncated" ]] || fail "journal-check modified truncated journal"

echo "== journal-check --json =="
CHECK_JSON="$(run_ok check-json --journal-check --journal-dir "$WORK/entries" --json)"
CHECK_JSON_REORDER="$(run_ok check-json-reorder --json --journal-check --journal-dir "$WORK/entries")"
[[ "$CHECK_JSON" == "$CHECK_JSON_REORDER" ]] || fail "journal-check JSON is not deterministic or flag-order independent"
[[ "$(printf '%s\n' "$CHECK_JSON" | wc -l)" -eq 1 ]] || fail "journal-check JSON must be one line"
python3 - "$CHECK_JSON" "$WORK/entries/world.journal" <<'PY' || fail "journal-check JSON schema mismatch"
import json, os, sys
doc = json.loads(sys.argv[1])
assert list(doc.keys()) == ["status", "path", "entries", "next_seq", "bytes", "recovery"], list(doc.keys())
assert doc["status"] == "ok" and doc["path"] == sys.argv[2], doc
assert doc["entries"] == 3 and doc["next_seq"] == 4, doc
assert doc["bytes"] == os.path.getsize(sys.argv[2]), doc
assert doc["recovery"] == "journal.clean", doc
PY
[[ "$(snap_dir "$WORK/entries")" == "$BEFORE_entries" ]] || fail "journal-check --json modified entries"

CHECK_JSON_TRUNC="$(run_ok check-json-trunc --journal-check --journal-dir "$WORK/truncated" --json)"
python3 - "$CHECK_JSON_TRUNC" <<'PY' || fail "truncated journal-check JSON mismatch"
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "ok" and doc["entries"] == 3 and doc["next_seq"] == 4, doc
assert doc["recovery"] == "journal.truncated", doc
PY
[[ "$(snap_dir "$WORK/truncated")" == "$BEFORE_truncated" ]] || fail "journal-check --json modified truncated journal"

expect_journal_json_error check-json-missing journal.missing --journal-check --journal-dir "$WORK/missing" --json
[[ ! -e "$WORK/missing/world.journal" ]] || fail "journal-check --json created a missing journal"
expect_journal_json_error check-json-corrupt journal.checksum_mismatch --journal-check --journal-dir "$WORK/corrupt" --json
[[ "$(snap_dir "$WORK/corrupt")" == "$BEFORE_corrupt" ]] || fail "journal-check --json modified corrupt journal"

expect_journal_text_error check-json-equals journal.argument_invalid --journal-check --journal-dir "$WORK/entries" --json=1
expect_journal_text_error check-json-unknown journal.argument_invalid --journal-check --journal-dir "$WORK/entries" --bogus
expect_journal_text_error check-json-positional journal.argument_invalid --journal-check --journal-dir "$WORK/entries" extra
expect_journal_text_error check-json-mode-equals journal.argument_invalid --journal-check=1 --journal-dir "$WORK/entries"
expect_journal_json_error check-json-duplicate journal.argument_invalid --journal-check --journal-dir "$WORK/entries" --json --json
expect_journal_json_error check-json-missing-dir journal.dir_required --journal-check --json
[[ "$(snap_dir "$WORK/entries")" == "$BEFORE_entries" ]] || fail "strict journal-check flags modified entries"

echo "== usage errors =="
expect_error usage-missing-dir journal.dir_required --journal-summary
expect_error usage-dangling journal.argument_invalid --journal-summary --journal-dir
expect_error usage-equals journal.argument_invalid --journal-summary --journal-dir="$WORK"
[[ ! -e "$WORK/world.journal" ]] || fail "usage error created a journal"

echo "JOURNAL_SUMMARY_SMOKE status=ok header=1 entries=1 floor=1 missing=1 empty=1 malformed=1 corrupt=1 truncated=1 future=1 oversized=1 json=1 human=1 read_only=1 usage=1 journal_check=1"
