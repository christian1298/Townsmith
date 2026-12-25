#!/usr/bin/env bash
# 200% UI-scale layout contract (docs/13, docs/102).
#
# Forward-compat probe: the shipped UI-scale setting caps at 150%, so both
# runs set the root window factor directly (nothing is persisted).
#   1. Main menu: reuses the 150% Settings-overlay contract and asserts
#      EN/DE/pseudo labels fit, no control leaves the scroll's horizontal
#      extent, and the action buttons stay reachable.
#   2. World: boots the real world scene at 1920x1080 (960x540 logical) and
#      asserts the HUD, F1 dashboard, and pause overlay stay inside the
#      viewport with no clipped text in EN/DE/pseudo. It then boots the real
#      main menu at the same scale and asserts every menu button is reachable
#      inside the menu scroll and focus can reach Quit.
#
# Success:
#   LAYOUT_200_SMOKE status=ok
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

SMOKE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith_layout_200.XXXXXX")"
PSEUDO_JSON="$SMOKE_DIR/pseudo.json"
trap 'rm -rf "$SMOKE_DIR"' EXIT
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

# --- 1. Main menu + Settings overlay --------------------------------------
set +e
MENU_OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://main_menu.tscn \
	-- --ui-scale-layout-smoke --layout-scale=2.0 "--pseudo-locale=$PSEUDO_JSON" 2>&1)"
MENU_STATUS=$?
set -e
printf '%s\n' "$MENU_OUTPUT"
if [[ $MENU_STATUS -ne 0 ]]; then
	echo "200% main-menu layout smoke failed: Godot exited with status $MENU_STATUS" >&2
	exit 1
fi
MENU_LINE="$(grep "LAYOUT_200 " <<<"$MENU_OUTPUT" | tail -1 || true)"
if [[ ! "$MENU_LINE" =~ ^LAYOUT_200\ status=ok\ checks=[0-9]+\ en=ok\ de=ok\ pseudo=ok\ scale=2\.0$ ]]; then
	echo "200% main-menu layout contract mismatch: ${MENU_LINE:-no marker}" >&2
	exit 1
fi

# --- 2. World HUD / F1 dashboard / pause overlay ---------------------------
mkdir -p "$SMOKE_DIR/data"
set +e
WORLD_OUTPUT="$(XDG_DATA_HOME="$SMOKE_DIR/data" timeout 180s "$GODOT_BIN" --headless \
	--path "$ROOT/godot" res://layout_200_smoke.tscn \
	-- "--pseudo-locale=$PSEUDO_JSON" 2>&1)"
WORLD_STATUS=$?
set -e
printf '%s\n' "$WORLD_OUTPUT"
if [[ $WORLD_STATUS -ne 0 ]]; then
	echo "200% world layout smoke failed: Godot exited with status $WORLD_STATUS" >&2
	exit 1
fi
WORLD_LINE="$(grep "LAYOUT_200_WORLD " <<<"$WORLD_OUTPUT" | tail -1 || true)"
if [[ ! "$WORLD_LINE" =~ ^LAYOUT_200_WORLD\ status=ok\ checks=[0-9]+\ hud=1\ pause=1\ dashboard=1\ en=1\ de=1\ pseudo=1\ readonly=1$ ]]; then
	echo "200% world layout contract mismatch: ${WORLD_LINE:-no marker}" >&2
	exit 1
fi
MENU_LINE="$(grep "LAYOUT_200_MENU " <<<"$WORLD_OUTPUT" | tail -1 || true)"
if [[ ! "$MENU_LINE" =~ ^LAYOUT_200_MENU\ status=ok\ buttons=[0-9]+\ focus=quit\ scroll=1$ ]]; then
	echo "200% main-menu reachability contract mismatch: ${MENU_LINE:-no marker}" >&2
	exit 1
fi

# --- 3. District overview at 200% ------------------------------------------
DISTRICT_LINE="$(grep "LAYOUT_200_DISTRICT " <<<"$WORLD_OUTPUT" | tail -1 || true)"
if [[ ! "$DISTRICT_LINE" =~ ^LAYOUT_200_DISTRICT\ status=ok\ checks=[0-9]+\ stacked=1\ list=1\ detail=1\ en=1\ de=1\ pseudo=1$ ]]; then
	echo "200% district layout contract mismatch: ${DISTRICT_LINE:-no marker}" >&2
	exit 1
fi

echo "LAYOUT_200_SMOKE status=ok"
