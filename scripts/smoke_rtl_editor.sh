#!/usr/bin/env bash
# RTL blueprint editor shell mirroring contract (docs/16 §11c, docs/98).
#
# Builds the debug GDExtension when missing, imports once with the usual
# clean-worktree retry, runs the pseudo-RTL locale gate, generates an editor
# pseudo-RTL table with `scripts/check_pseudo_locale.py --rtl`, and boots the
# real editor at 1920x1080 under an isolated XDG_DATA_HOME. Requires:
#   RTL_EDITOR status=ok checks=<n> root=1 mirror=1 modals=1 state=1 pad=1 layout=1 switch=1 readonly=1 i18n=1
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

text = (root / "godot/editor_i18n.gd").read_text(encoding="utf-8")
rows = gate.parse_locale(text, "TABLES", "en")
table = {key: gate.pseudo_rtl(value) for key, value in rows}
out.write_text(json.dumps(table, ensure_ascii=False, sort_keys=True), encoding="utf-8")
PY

set +e
OUTPUT="$(XDG_DATA_HOME="$SMOKE_DIR/xdg" timeout 180s \
	"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
	--script res://rtl_editor_smoke.gd -- "--pseudo-rtl=$PSEUDO_JSON" "--rtl-editor-smoke" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$OUTPUT"; then
	echo "RTL editor smoke failed: parse or script error" >&2
	exit 1
fi
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "RTL editor smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^RTL_EDITOR status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^RTL_EDITOR\ status=ok\ checks=[0-9]+\ root=1\ mirror=1\ modals=1\ state=1\ pad=1\ layout=1\ switch=1\ readonly=1\ i18n=1$ ]]; then
	echo "RTL editor smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "$LINE"
echo "RTL_EDITOR_SMOKE OK"
