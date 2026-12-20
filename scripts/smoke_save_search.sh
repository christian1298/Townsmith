#!/usr/bin/env bash
# Headless contract for the save-slot picker search (docs/100 C-18, docs/101).
#
# Runs `godot/save_search_smoke.gd` against an isolated
# `user://save_search_smoke/` campaign root and proves case/diacritic-insensitive
# matching, the no-match line, empty-query reset, Esc clearing the query before
# closing, the search ⇄ sort ⇄ rows ⇄ footer focus ring, EN/DE labels, and that
# the four sorts (legacy name/population/age plus saved) are in place. It prints:
#
#   SAVE_SEARCH status=ok checks=N search=1 nomatch=1 fold=1 escape=1 i18n=1 pad=1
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

OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://save_search_smoke.tscn 2>&1)"
printf '%s\n' "$OUTPUT"

CONTRACT='^SAVE_SEARCH status=ok checks=[0-9]+ search=1 nomatch=1 fold=1 escape=1 i18n=1 pad=1$'
if ! grep -qE "$CONTRACT" <<<"$OUTPUT"; then
	echo "Save search contract mismatch: $(grep -E '^SAVE_SEARCH ' <<<"$OUTPUT" || echo 'no marker')" >&2
	exit 1
fi

echo "SAVE_SEARCH_SMOKE status=ok"
