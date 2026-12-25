#!/usr/bin/env bash
# Deterministic smoke for `townsmith-content definitions` (docs/91/92/101).
#
# Runs the real CLI on the committed packs, a temporary three-pack fixture
# (content/mods + examples/mod), and the base content directory twice; checks
# strict JSON, shared-core ordering/provenance, all six kind filters, id
# found/missing, pack/namespace filters, bounded-field metadata, text output,
# stable error codes and exit codes, read-only inputs, and byte determinism.
# Ends with:
#
#   CONTENT_CLI_DEFINITIONS status=ok checks=<n> packs=3 definitions=22 entries=22 kinds=6 base=23 filters=10 errors=5 deterministic=1 checksum=blake3:<64 hex>
#   CONTENT_CLI_DEFINITIONS_SMOKE OK
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BIN="${CARGO_TARGET_DIR:-$ROOT/target}/debug/townsmith-content"
if [[ ! -x "$BIN" ]]; then
	cargo build -q -p townsmith-content
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-content-definitions-smoke.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/root" "$TMP/bad-manifest/broken" "$TMP/bad-doc/broken"
cp -R content/mods/. "$TMP/root/"
cp -R examples/mod/. "$TMP/root/"

printf '{bad' >"$TMP/bad-manifest/broken/mod.json"
printf '{"format_version":1,"id":"broken:pack","version":"1.0.0"}' \
	>"$TMP/bad-doc/broken/mod.json"
printf '{bad' >"$TMP/bad-doc/broken/materials.json"

find content/mods content/base examples/mod -type f -print0 |
	sort -z | xargs -0 sha256sum >"$TMP/before.sha"

# --- success listings, each run twice for byte determinism -----------------
"$BIN" definitions "$TMP/root" --json >"$TMP/fixture.a.json"
"$BIN" definitions "$TMP/root" --json >"$TMP/fixture.b.json"
cmp -s "$TMP/fixture.a.json" "$TMP/fixture.b.json"
"$BIN" definitions "$TMP/root" >"$TMP/fixture.a.txt"
"$BIN" definitions "$TMP/root" >"$TMP/fixture.b.txt"
cmp -s "$TMP/fixture.a.txt" "$TMP/fixture.b.txt"
"$BIN" definitions "$ROOT/content/base" --json >"$TMP/base.a.json"
"$BIN" definitions "$ROOT/content/base" --json >"$TMP/base.b.json"
cmp -s "$TMP/base.a.json" "$TMP/base.b.json"

# --- filters ---------------------------------------------------------------
for kind in materials props rooms recipes buildings tech; do
	"$BIN" definitions "$TMP/root" --kind "$kind" --json >"$TMP/filter-$kind.json"
done
"$BIN" definitions "$TMP/root" --kind buildings \
	--id copper:smelter_house --json >"$TMP/filter-id.json"
"$BIN" definitions "$TMP/root" --id copper:absent --json >"$TMP/filter-id-missing.json"
"$BIN" definitions "$TMP/root" --pack example:copper_age --json >"$TMP/filter-pack.json"
"$BIN" definitions "$TMP/root" --namespace copper --kind tech --json \
	>"$TMP/filter-namespace.json"

# --- error paths -----------------------------------------------------------
run_capture_status() {
	local label="$1"
	shift
	set +e
	"$@" >"$TMP/$label.out" 2>"$TMP/$label.err"
	local status=$?
	set -e
	printf '%s' "$status" >"$TMP/$label.status"
}

run_capture_status unknown-kind-text "$BIN" definitions "$TMP/root" --kind bogus
run_capture_status unknown-kind-json "$BIN" definitions "$TMP/root" --kind bogus --json
run_capture_status missing-dir-json "$BIN" definitions "$TMP/does-not-exist" --json
run_capture_status bad-manifest-json "$BIN" definitions "$TMP/bad-manifest" --json
run_capture_status bad-doc-json "$BIN" definitions "$TMP/bad-doc" --json
run_capture_status usage "$BIN" definitions "$TMP/root" --bogus

find content/mods content/base examples/mod -type f -print0 |
	sort -z | xargs -0 sha256sum >"$TMP/after.sha"
if ! diff -u "$TMP/before.sha" "$TMP/after.sha"; then
	echo "smoke_content_cli_definitions: input content changed" >&2
	exit 1
fi

python3 - "$TMP" <<'PY'
import json
import math
import pathlib
import sys

tmp = pathlib.Path(sys.argv[1])
checks = 0


def check(condition: bool, label: str) -> None:
    global checks
    if not condition:
        raise SystemExit(f"definitions smoke mismatch at {label}")
    checks += 1


def strict_json(path: pathlib.Path):
    raw = path.read_bytes()
    check(raw.endswith(b"\n"), f"{path.name} ends with newline")
    check(raw.count(b"\n") == 1, f"{path.name} is one line")
    text = raw[:-1].decode("utf-8")
    check("NaN" not in text and "Infinity" not in text, f"{path.name} finite")
    doc = json.loads(text)
    check(isinstance(doc, dict), f"{path.name} object")

    def finite(value):
        if isinstance(value, float):
            check(math.isfinite(value), f"{path.name} finite number")
        elif isinstance(value, dict):
            for item in value.values():
                finite(item)
        elif isinstance(value, list):
            for item in value:
                finite(item)

    finite(doc)
    return doc


def status_of(label: str) -> int:
    return int((tmp / f"{label}.status").read_text().strip())


def error_doc(label: str, code: str):
    check(status_of(label) == 2, f"{label} exit 2")
    stderr = (tmp / f"{label}.err").read_text()
    check(f"code={code}" in stderr, f"{label} stderr code")
    out = (tmp / f"{label}.out").read_bytes()
    if out:
        doc = strict_json(tmp / f"{label}.out")
        check(doc.get("status") == "error", f"{label} status error")
        check(doc.get("code") == code, f"{label} json code")
        check(isinstance(doc.get("message"), str), f"{label} message")
    return out


KIND_ORDER = ["materials", "props", "rooms", "recipes", "buildings", "tech"]

fixture = strict_json(tmp / "fixture.a.json")
check(fixture["status"] == "ok", "fixture status")
check(fixture["packs"] == 3, "fixture packs")
check(
    fixture["order"] == ["copper:age", "example:copper_age", "tutorial:town"],
    "fixture order",
)
check(fixture["definitions"] == 22, "fixture definitions")
check(fixture["matched"] == 22, "fixture matched")
check(fixture["returned"] == 22, "fixture returned")
check(fixture["omitted"] == 0, "fixture omitted")
check(fixture["truncated"] is False, "fixture truncated")
check(fixture["limit"] == 4096, "fixture limit")
check(
    fixture["kinds"]
    == {"materials": 7, "props": 7, "rooms": 5, "recipes": 1, "buildings": 1, "tech": 1},
    "fixture kinds",
)
check(
    fixture["filters"] == {"kind": None, "id": None, "pack": None, "namespace": None},
    "fixture filters",
)
checksum = fixture["checksum"]
check(
    checksum
    == "blake3:e2afced390b0897c3a7279b019b1b5f95982efeeb9eb038e694a1115c36b5f27",
    "fixture checksum",
)
entries = fixture["entries"]
check(len(entries) == 22, "fixture entries length")
last = (-1, "")
seen = set()
for entry in entries:
    check(
        set(entry)
        == {"kind", "id", "name", "source", "pack_id", "pack_version", "definition"},
        "entry fields",
    )
    kind = entry["kind"]
    ident = entry["id"]
    kind_index = KIND_ORDER.index(kind)
    check((kind_index, ident) > last, f"entry order {kind}/{ident}")
    last = (kind_index, ident)
    check((kind, ident) not in seen, f"entry unique {kind}/{ident}")
    seen.add((kind, ident))
    check(entry["source"] == "live", f"entry source {ident}")
    check(entry["pack_id"] in {"copper:age", "example:copper_age", "tutorial:town"}, f"entry pack {ident}")
    check(entry["pack_version"] == "0.1.0", f"entry version {ident}")
    check(isinstance(entry["name"], str) and entry["name"], f"entry name {ident}")
    definition = entry["definition"]
    check(definition["id"] == ident, f"definition id {ident}")
check(set(e["kind"] for e in entries) == set(KIND_ORDER), "all six kinds present")
check(entries[0]["kind"] == "materials", "first kind materials")
check(entries[-1]["kind"] == "tech", "last kind tech")

fixture_text = (tmp / "fixture.a.txt").read_text().splitlines()
check(len(fixture_text) == 23, "fixture text lines")
check(fixture_text[0].startswith("DEFINITION kind=materials id="), "text first line")
check(all(line.startswith("DEFINITION kind=") for line in fixture_text[:-1]), "text entries")
check(
    fixture_text[-1]
    == "CONTENT_DEFINITIONS status=ok packs=3 order=copper:age,example:copper_age,tutorial:town"
    " definitions=22 matched=22 returned=22 omitted=0 materials=7 props=7 rooms=5"
    " recipes=1 buildings=1 tech=1 checksum="
    + checksum,
    "text summary",
)

base = strict_json(tmp / "base.a.json")
check(base["status"] == "ok", "base status")
check(base["packs"] == 0, "base packs")
check(base["order"] == [], "base order")
check(base["definitions"] == 23, "base definitions")
check(base["matched"] == 23 and base["returned"] == 23, "base counts")
check(
    base["kinds"]
    == {"materials": 8, "props": 8, "rooms": 7, "recipes": 0, "buildings": 0, "tech": 0},
    "base kinds",
)
check(len(base["entries"]) == 23, "base entries")
check(
    all(
        entry["source"] == "base"
        and entry["pack_id"] is None
        and entry["pack_version"] is None
        and entry["id"].startswith("base:")
        for entry in base["entries"]
    ),
    "base provenance",
)

expected_kinds = {
    "materials": 7,
    "props": 7,
    "rooms": 5,
    "recipes": 1,
    "buildings": 1,
    "tech": 1,
}
for kind, expected in expected_kinds.items():
    doc = strict_json(tmp / f"filter-{kind}.json")
    check(doc["status"] == "ok", f"{kind} status")
    check(doc["definitions"] == 22, f"{kind} definitions total")
    check(doc["matched"] == expected and doc["returned"] == expected, f"{kind} counts")
    check(doc["filters"]["kind"] == kind, f"{kind} filter echo")
    check(len(doc["entries"]) == expected, f"{kind} entries length")
    check(all(entry["kind"] == kind for entry in doc["entries"]), f"{kind} entries kind")

found = strict_json(tmp / "filter-id.json")
check(found["matched"] == 1 and found["returned"] == 1, "id filter counts")
check(found["entries"][0]["id"] == "copper:smelter_house", "id filter id")
check(found["entries"][0]["kind"] == "buildings", "id filter kind")
check(found["filters"]["id"] == "copper:smelter_house", "id filter echo")

missing = strict_json(tmp / "filter-id-missing.json")
check(missing["status"] == "ok", "missing id status")
check(missing["matched"] == 0 and missing["returned"] == 0, "missing id counts")
check(missing["entries"] == [], "missing id entries")
check(missing["filters"]["id"] == "copper:absent", "missing id echo")

pack = strict_json(tmp / "filter-pack.json")
check(pack["matched"] == 8 and pack["returned"] == 8, "pack filter counts")
check(all(e["pack_id"] == "example:copper_age" for e in pack["entries"]), "pack filter entries")

namespace = strict_json(tmp / "filter-namespace.json")
check(namespace["matched"] == 1 and namespace["returned"] == 1, "namespace filter counts")
check(namespace["entries"][0]["id"] == "copper:copper_smelting", "namespace filter id")
check(namespace["filters"]["namespace"] == "copper", "namespace filter echo")

# --- strict errors ---------------------------------------------------------
out = error_doc("unknown-kind-text", "content.definition_kind")
check(out == b"", "unknown-kind text stdout empty")
err = (tmp / "unknown-kind-text.err").read_text()
check("CONTENT_DEFINITIONS status=error code=content.definition_kind" in err, "unknown-kind stderr marker")
error_doc("unknown-kind-json", "content.definition_kind")
error_doc("missing-dir-json", "content.directory_missing")
error_doc("bad-manifest-json", "content.invalid_manifest")
error_doc("bad-doc-json", "docs.invalid_json")
usage_out = error_doc("usage", "usage")
check(usage_out == b"", "usage stdout empty")
usage_err = (tmp / "usage.err").read_text()
check("CONTENT_CLI status=error code=usage" in usage_err, "usage stderr marker")

print(
    "CONTENT_CLI_DEFINITIONS status=ok"
    f" checks={checks}"
    " packs=3 definitions=22 entries=22 kinds=6 base=23 filters=10 errors=5"
    " deterministic=1"
    f" checksum={checksum}"
)
PY

echo "CONTENT_CLI_DEFINITIONS_SMOKE OK"
