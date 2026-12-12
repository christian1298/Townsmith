#!/usr/bin/env bash
# Read-only world stats command (docs/104 §5b).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIXTURE="$ROOT/benchmarks/saves/migration_v1_min.json"
BIN="$ROOT/target/debug/townsmith-server"
if [[ ! -x "$BIN" ]]; then
	cargo build -q -p townsmith-server
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

TEXT="$("$BIN" --stats --save "$FIXTURE")"
if [[ ! "$TEXT" =~ ^SERVER_STATS\ status=ok\ version=1\ content=base\ bytes=[0-9]+\ buildings=131\ roads=0\ placements=1\ population=3277\ districts=0\ checksum=[0-9a-f]+$ ]]; then
	echo "stats contract mismatch: $TEXT" >&2
	exit 1
fi
JSON="$("$BIN" --stats --save "$FIXTURE" --json)"
python3 - "$JSON" <<'PY'
import json, sys
doc = json.loads(sys.argv[1])
assert doc["status"] == "ok", doc
assert doc["population"] == 3277, doc
assert doc["buildings"] == 131, doc
assert doc["placements"] == 1, doc
assert doc["roads"] == 0, doc
PY
printf '{bad\n' > "$TMP/bad.json"
set +e
ERR="$("$BIN" --stats --save "$TMP/bad.json" 2>&1)"
STATUS=$?
set -e
if [[ $STATUS -ne 1 || ! "$ERR" =~ code=save\. ]]; then
	echo "corrupt save contract mismatch: status=$STATUS $ERR" >&2
	exit 1
fi
BEFORE="$(sha256sum "$FIXTURE" | cut -d' ' -f1)"
"$BIN" --stats --save "$FIXTURE" >/dev/null
AFTER="$(sha256sum "$FIXTURE" | cut -d' ' -f1)"
if [[ "$BEFORE" != "$AFTER" ]]; then
	echo "stats modified the save" >&2
	exit 1
fi
echo "SERVER_STATS_SMOKE status=ok text=1 json=1 corrupt=1 readonly=1"
