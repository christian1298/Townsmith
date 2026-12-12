#!/usr/bin/env bash
# Content loader/registry parity smoke (docs/101).
#
# Validates the committed base packs and the data-only example mod through one
# temporary root, then checks that the CLI report's `registry` object agrees
# with the legacy counts in the same report. The integration test
# `parity_matches_the_runtime_registry` pins the same report against the actual
# `core_city` runtime registry.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

BIN="target/debug/townsmith-content"
if [ ! -x "$BIN" ]; then
  cargo build -q -p townsmith-content
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp -R content/mods/. "$TMP/"
cp -R examples/mod/. "$TMP/"

REPORT="$("$BIN" validate "$TMP" --json)"
RESOLVED="$("$BIN" resolve "$TMP" --json)"

python3 - "$REPORT" "$RESOLVED" <<'PY'
import json
import sys

report = json.loads(sys.argv[1])
resolved = json.loads(sys.argv[2])
assert report["status"] == "ok", report
assert resolved["status"] == "ok", resolved

registry = report["registry"]
assert registry["packs"] == report["packs"], report
assert registry["documents"] == report["keys"], report
assert resolved["packs"] == registry["packs"], resolved
assert resolved["definitions"] == registry["documents"], resolved
assert resolved["checksum"] == registry["checksum"], resolved
assert len(registry["ids"]) == registry["documents"], registry
assert registry["ids"] == sorted(set(registry["ids"])), registry
assert sum(registry["kinds"].values()) == registry["documents"], registry

checksum = registry["checksum"]
assert checksum.startswith("blake3:") and len(checksum) == 71, checksum

print(
    "CONTENT_PARITY status=ok"
    f" packs={registry['packs']}"
    f" documents={registry['documents']}"
    f" ids={len(registry['ids'])}"
    f" checksum={checksum.removeprefix('blake3:')}"
)
PY
