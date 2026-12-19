#!/usr/bin/env bash
# Versioned Settings export/import smoke (docs/102).
#
# Covers canonical deterministic export/checksum, all-key round-trip, atomic
# overwrite/bounds/IO failures, Cancel-first import confirmation, every
# validation refusal leaving live controls/live statics/disk byte-identical,
# rollback on save failure, profile isolation, search/focus/pad integration,
# EN/DE/pseudo copy, and no real settings writes under an isolated XDG data
# directory and `--profile settings_export_import_smoke`.
#
# Requires:
#   SETTINGS_EXPORT_IMPORT status=ok checks=<n> export=1 import=1 confirm=1
#     cancel=1 checksum=1 refuse=1 preserve=1 focus=1 pad=1 i18n=1 readonly=1
#   SETTINGS_EXPORT_IMPORT_SMOKE status=ok
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import in a clean worktree. Retry once.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
export XDG_DATA_HOME="$TMP_ROOT/data"
mkdir -p "$XDG_DATA_HOME"
PSEUDO_JSON="$TMP_ROOT/settings_export_import_pseudo.json"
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

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --fixed-fps 60 \
	--path "$ROOT/godot" res://settings_export_import_smoke.tscn -- \
	--profile settings_export_import_smoke \
	"--pseudo-locale=$PSEUDO_JSON" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Settings export/import smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^SETTINGS_EXPORT_IMPORT status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Settings export/import smoke failed: no SETTINGS_EXPORT_IMPORT marker" >&2
	exit 1
fi
CONTRACT='^SETTINGS_EXPORT_IMPORT status=ok checks=[0-9]+ export=1 import=1 confirm=1 cancel=1 checksum=1 refuse=1 preserve=1 focus=1 pad=1 i18n=1 readonly=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Settings export/import contract mismatch: $LINE" >&2
	exit 1
fi
if grep -q '^SETTINGS_EXPORT_IMPORT_FAIL ' <<<"$OUTPUT"; then
	echo "Settings export/import smoke failed: a check reported a failure" >&2
	exit 1
fi
if ! grep -qx 'SETTINGS_EXPORT_IMPORT_SMOKE status=ok' <<<"$OUTPUT"; then
	echo "Settings export/import smoke failed: no SETTINGS_EXPORT_IMPORT_SMOKE marker" >&2
	exit 1
fi

echo "$LINE"
echo "SETTINGS_EXPORT_IMPORT_SMOKE status=ok"
