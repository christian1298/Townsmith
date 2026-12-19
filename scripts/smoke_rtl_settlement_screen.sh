#!/usr/bin/env bash
# RTL mirroring contract for the connected-capable settlement screen
# (docs/16 §11c, docs/48).
#
# Builds the debug GDExtension when missing, imports once with the usual
# clean-worktree retry, generates a pseudo-RTL world table with
# `scripts/check_pseudo_locale.py --rtl`, and runs the headless screen contract
# at 1920x1080 under an isolated XDG_DATA_HOME. Requires:
#   RTL_SETTLEMENT_SCREEN status=ok checks=<n> rtl=1 en=1 pad=1 values=1 readonly=1 i18n=1
# and prints RTL_SETTLEMENT_SCREEN_SMOKE OK.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "Building debug GDExtension..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(cd "$(mktemp -d)" && pwd)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
PSEUDO_JSON="$SMOKE_DIR/pseudo_rtl.json"
RTL_REPORT="$SMOKE_DIR/pseudo_rtl_report.json"

set +e
RTL_GATE_OUT="$(python3 "$ROOT/scripts/check_pseudo_locale.py" --rtl --report "$RTL_REPORT" 2>&1)"
RTL_GATE_STATUS=$?
set -e
if [[ $RTL_GATE_STATUS -ne 0 ]]; then
	printf '%s\n' "$RTL_GATE_OUT" >&2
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
OUTPUT="$(LC_ALL=C LANG=C XDG_DATA_HOME="$SMOKE_DIR/xdg" timeout 180s \
	"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
	res://rtl_settlement_screen_smoke.tscn -- "--pseudo-rtl=$PSEUDO_JSON" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "RTL settlement screen smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$OUTPUT"; then
	echo "RTL settlement screen smoke failed: script error or parse error in output" >&2
	exit 1
fi

LINE="$(grep '^RTL_SETTLEMENT_SCREEN status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^RTL_SETTLEMENT_SCREEN\ status=ok\ checks=[0-9]+\ rtl=1\ en=1\ pad=1\ values=1\ readonly=1\ i18n=1$ ]]; then
	echo "RTL settlement screen smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "$LINE"
echo "RTL_SETTLEMENT_SCREEN_SMOKE OK"
