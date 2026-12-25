#!/usr/bin/env bash
# RTL mirroring contract for the sixteen newer F1 dashboard panels
# (docs/16 §11c, docs/102, docs/101).
#
# Generates a pseudo-RTL world table with `scripts/check_pseudo_locale.py
# --rtl`, then runs `godot/rtl_panels_smoke.tscn` twice under isolated XDG
# directories at 1920x1080. Both runs must print identical deterministic
# markers:
#
#   RTL_PANELS status=ok checks=<n> panels=16 rtl=1 en=1 layout=1 data=1 \
#     focus=1 pad=1 theme=1 restore=1 i18n=1 readonly=1
#
# No display or human input is required.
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

SMOKE_DIR="$(mktemp -d)"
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

CONTRACT='^RTL_PANELS status=ok checks=[0-9]+ panels=16 rtl=1 en=1 layout=1 data=1 focus=1 pad=1 theme=1 restore=1 i18n=1 readonly=1$'

# One isolated run. `$1` is the run label, `$2` its private XDG root.
run_once() {
	local label="$1"
	local home="$2"
	local output
	local godot_status
	mkdir -p "$home/data" "$home/config" "$home/cache"
	set +e
	output="$(
		XDG_DATA_HOME="$home/data" \
		XDG_CONFIG_HOME="$home/config" \
		XDG_CACHE_HOME="$home/cache" \
		timeout 180s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
			res://rtl_panels_smoke.tscn -- "--pseudo-rtl=$PSEUDO_JSON" 2>&1
	)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "RTL panels smoke failed ($label): Godot exited with status $godot_status" >&2
		exit 1
	fi

	grep '^RTL_PANELS' <<<"$output" || true
}

MARKERS_A="$(run_once first "$SMOKE_DIR/first")"
MARKERS_B="$(run_once second "$SMOKE_DIR/second")"

STATUS_LINE="$(grep '^RTL_PANELS status=' <<<"$MARKERS_A" | tail -1 || true)"
if [[ -z "$STATUS_LINE" ]]; then
	echo "RTL panels smoke failed: no RTL_PANELS status marker" >&2
	exit 1
fi
if [[ ! "$STATUS_LINE" =~ $CONTRACT ]]; then
	echo "RTL panels smoke contract mismatch: $STATUS_LINE" >&2
	exit 1
fi
if [[ "$MARKERS_A" != "$MARKERS_B" ]]; then
	echo "RTL panels smoke is not deterministic: the two isolated runs differ" >&2
	diff <(printf '%s\n' "$MARKERS_A") <(printf '%s\n' "$MARKERS_B") >&2 || true
	exit 1
fi

printf '%s\n' "$STATUS_LINE"
echo "RTL_PANELS_SMOKE OK"
