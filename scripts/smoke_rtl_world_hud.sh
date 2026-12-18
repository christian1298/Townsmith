#!/usr/bin/env bash
# RTL world HUD/dashboard mirroring contract (docs/16 §11c, docs/100 B-139,
# docs/101).
#
# Builds the debug GDExtension when missing, imports once with the usual
# clean-worktree retry, generates a pseudo-RTL world table with
# `scripts/check_pseudo_locale.py --rtl`, and runs the headless world scene at
# 1920x1080 under an isolated XDG_DATA_HOME. Requires:
#   RTL_WORLD_HUD status=ok checks=<n> hud=1 dashboard=1 chips=1 toast=1 panel=1 switch=1 pad=1 layout=1 readonly=1 i18n=1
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

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(cd "$(mktemp -d)" && pwd)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
PSEUDO_JSON="$SMOKE_DIR/pseudo_rtl.json"
RTL_REPORT="$SMOKE_DIR/pseudo_rtl_report.json"

python3 "$ROOT/scripts/check_pseudo_locale.py" --rtl --report "$RTL_REPORT" >/dev/null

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
OUTPUT="$(XDG_DATA_HOME="$SMOKE_DIR/xdg" timeout 180s \
	"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
	res://rtl_world_hud_smoke.tscn -- "--pseudo-rtl=$PSEUDO_JSON" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "RTL world HUD smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^RTL_WORLD_HUD status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^RTL_WORLD_HUD\ status=ok\ checks=[0-9]+\ hud=1\ dashboard=1\ chips=1\ toast=1\ panel=1\ switch=1\ pad=1\ layout=1\ readonly=1\ i18n=1$ ]]; then
	echo "RTL world HUD smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "$LINE"
echo "RTL_WORLD_HUD_SMOKE OK"
