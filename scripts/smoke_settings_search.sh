#!/usr/bin/env bash
# Live main-menu Settings search smoke (docs/102).
#
# Runs the Settings overlay with an isolated `--profile settings_search_smoke`
# and a generated pseudo-locale table. Covers label/description/option/group/
# action matching, trimmed case-insensitive queries, pending values surviving
# search, distinct no-match + live region, Clear, hidden-focus fallback and
# closed focus loop, typed-key isolation, Cancel/Reset/Save, EN/DE/pseudo at
# 150% bounds, and no real settings writes. The generic coverage pass also
# searches every modeled MenuSettings row by its own EN and DE label, checks
# every registered row finds itself, and fails on an unindexed Settings row.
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

PSEUDO_JSON="$(mktemp "${TMPDIR:-/tmp}/townsmith_settings_search_pseudo.XXXXXX.json")"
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

set +e
OUTPUT="$(timeout 90s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
	res://main_menu.tscn -- --settings-search-smoke \
	--profile settings_search_smoke "--pseudo-locale=$PSEUDO_JSON" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Settings search smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^SETTINGS_SEARCH status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Settings search smoke failed: no SETTINGS_SEARCH marker" >&2
	exit 1
fi
CONTRACT='^SETTINGS_SEARCH status=ok checks=[0-9]+ label=1 desc=1 option=1 action=1 pending=1 nomatch=1 reopen=1 reset=1 clear=1 keys=1 focus=1 pad=1 save=1 cancel=1 i18n=1 layout=1 nowrite=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Settings search contract mismatch: $LINE" >&2
	exit 1
fi
if grep -q '^SETTINGS_SEARCH_FAIL ' <<<"$OUTPUT"; then
	echo "Settings search smoke failed: a check reported a failure" >&2
	exit 1
fi
COVERAGE_LINE="$(grep '^SETTINGS_SEARCH_COVERAGE status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$COVERAGE_LINE" ]]; then
	echo "Settings search coverage failed: no SETTINGS_SEARCH_COVERAGE marker" >&2
	exit 1
fi
COVERAGE_CONTRACT='^SETTINGS_SEARCH_COVERAGE status=ok modeled=[0-9]+ findable=[0-9]+ panel=[0-9]+ entries=[0-9]+ en=1 de=1 nomatch=1 clear=1$'
if [[ ! "$COVERAGE_LINE" =~ $COVERAGE_CONTRACT ]]; then
	echo "Settings search coverage contract mismatch: $COVERAGE_LINE" >&2
	exit 1
fi

echo "$LINE"
echo "$COVERAGE_LINE"
echo "SETTINGS_SEARCH_SMOKE status=ok"
