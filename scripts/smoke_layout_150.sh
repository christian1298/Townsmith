#!/usr/bin/env bash
# 150% UI scale main-menu layout contract (docs/101).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
set +e
PSEUDO_JSON="$(mktemp "${TMPDIR:-/tmp}/townsmith_layout_150_pseudo.XXXXXX.json")"
trap 'rm -f "$PSEUDO_JSON"' EXIT
python3 - "$ROOT" "$PSEUDO_JSON" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
out = Path(sys.argv[2])
sys.path.insert(0, str(root / "scripts"))
import check_pseudo_locale as gate

text = (root / "godot/world_i18n.gd").read_text(encoding="utf-8")
rows = gate.parse_locale(text, "TABLES", "en")
table = {key: gate.pseudo(value) for key, value in rows}
out.write_text(json.dumps(table, ensure_ascii=False, sort_keys=True), encoding="utf-8")
PY
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn -- --ui-scale-layout-smoke "--pseudo-locale=$PSEUDO_JSON" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "150% layout smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "LAYOUT_150 " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^LAYOUT_150\ status=ok\ checks=[0-9]+\ en=ok\ de=ok\ pseudo=ok\ scale=1\.5$ ]]; then
	echo "150% layout contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "LAYOUT_150_SMOKE status=ok"
