#!/usr/bin/env bash
# Headless contract for the shared Settings rows Copy / Export TSV actions
# (docs/102, docs/86).
#
# Runs `godot/settings_export_smoke.tscn` twice headless under isolated
# XDG_DATA_HOME directories with a generated pseudo-locale table, then requires
# identical markers:
#   SETTINGS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 search=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#   SETTINGS_EXPORT_SMOKE OK ...
# Covers exact EN/DE TSV, canonical 30-row/10-column order, missing/invalid
# `—` reasons, TSV escaping, search/scroll/focus independence, atomic export,
# refusal/bounds/IO paths, focus/pad/Ctrl+C routing, pseudo bounds, and
# unchanged settings/bindings/live statics.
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
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
PSEUDO_JSON="$SMOKE_DIR/pseudo.json"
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

CONTRACT='^SETTINGS_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 search=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	mkdir -p "$data_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://settings_export_smoke.tscn -- \
		--profile settings_export_smoke \
		"--pseudo-locale=$PSEUDO_JSON" 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Settings export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Settings export smoke failed: missing translation key" >&2
		exit 1
	fi
	if grep -q '^SETTINGS_EXPORT_FAIL ' <<<"$output"; then
		echo "Settings export smoke failed: a check reported a failure" >&2
		exit 1
	fi
	marker="$(grep '^SETTINGS_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Settings export smoke contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Settings export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Settings export smoke failed: locale table is not green" >&2
	exit 1
fi
echo "SETTINGS_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
