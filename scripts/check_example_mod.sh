#!/usr/bin/env bash
# Validate the clean-install data-only example mod (docs/91).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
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
