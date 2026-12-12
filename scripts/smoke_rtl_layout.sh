#!/usr/bin/env bash
# RTL groundwork and pseudo-RTL layout smoke (docs/16 §11c, docs/101).
#
# 1. Runs the pseudo-locale gate in RTL mode and asserts the bidi phase.
# 2. Builds a pseudo-RTL table from the runtime world strings.
# 3. Runs the headless layout contract at 100% and 150% UI scale.
#
# Success prints the Godot marker:
#   RTL_LAYOUT status=ok checks=N dir=1 mirror=1 fallback=1 pseudo=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || true
fi

PSEUDO_JSON="$(mktemp "${TMPDIR:-/tmp}/townsmith_rtl_pseudo.XXXXXX.json")"
RTL_REPORT="$(mktemp "${TMPDIR:-/tmp}/townsmith_rtl_report.XXXXXX.json")"
trap 'rm -f "$PSEUDO_JSON" "$RTL_REPORT"' EXIT

set +e
RTL_GATE_OUT="$(python3 "$ROOT/scripts/check_pseudo_locale.py" --rtl --report "$RTL_REPORT" 2>&1)"
RTL_GATE_STATUS=$?
set -e
printf '%s\n' "$RTL_GATE_OUT"
if [[ $RTL_GATE_STATUS -ne 0 ]]; then
	echo "Pseudo-RTL gate failed: exit $RTL_GATE_STATUS" >&2
	exit 1
fi
if ! grep -Eq '^PSEUDO_LOCALE_RTL editor=[0-9]+ world=[0-9]+ content=[0-9]+ long=[0-9]+ dir=rtl status=ok$' <<<"$RTL_GATE_OUT"; then
	echo "Pseudo-RTL gate marker mismatch" >&2
	exit 1
fi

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
table = {key: gate.pseudo_rtl(value) for key, value in rows}
out.write_text(json.dumps(table, ensure_ascii=False, sort_keys=True), encoding="utf-8")
PY

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	--script res://rtl_layout_smoke.gd -- "--pseudo-rtl=$PSEUDO_JSON" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "RTL layout smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^RTL_LAYOUT ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^RTL_LAYOUT\ status=ok\ checks=[0-9]+\ dir=1\ mirror=1\ fallback=1\ pseudo=1$ ]]; then
	echo "RTL layout contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "RTL_LAYOUT_SMOKE status=ok"
