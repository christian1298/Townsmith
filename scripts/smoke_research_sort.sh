#!/usr/bin/env bash
# Deterministic sort contract for the Ctrl+R research tree modal (docs/61,
# docs/102).
#
# Builds the debug GDExtension, imports once with the clean-worktree retry,
# and runs `godot/research_sort_smoke.tscn` headless twice under an isolated
# temp XDG_DATA_HOME so save files never touch the developer profile. It
# requires:
#
#   RESEARCH_SORT status=ok checks=<n> name=1 status=1 cost=1 age=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers Default age-grouped preservation/reset, Name/Status/Cost/Age modes,
# deterministic id tie-breakers, filter-then-sort ordering, sorted Copy/Export
# TSV order with unchanged full-tree contract and caps, focus/pad/keyboard/
# mouse/RTL/typed-key behavior, EN/DE/pseudo bounds, and readonly no-write.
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

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"

PREV_LINE=""
for RUN in 1 2; do
	set +e
	OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://research_sort_smoke.tscn 2>&1)"
	GODOT_STATUS=$?
	set -e
	printf '%s\n' "$OUTPUT"

	if [[ $GODOT_STATUS -ne 0 ]]; then
		echo "Research sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$OUTPUT"; then
		echo "Research sort smoke failed: missing translation key" >&2
		exit 1
	fi

	LINE="$(grep '^RESEARCH_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
	if [[ ! "$LINE" =~ ^RESEARCH_SORT\ status=ok\ checks=[0-9]+\ name=1\ status=1\ cost=1\ age=1\ tie=1\ filter=1\ export=1\ focus=1\ pad=1\ i18n=1\ readonly=1$ ]]; then
		echo "Research sort smoke contract mismatch: ${LINE:-no marker}" >&2
		exit 1
	fi
	if [[ -n "$PREV_LINE" && "$LINE" != "$PREV_LINE" ]]; then
		echo "Research sort smoke non-deterministic: '$PREV_LINE' != '$LINE'" >&2
		exit 1
	fi
	PREV_LINE="$LINE"
done

echo "RESEARCH_SORT_SMOKE OK ${PREV_LINE#RESEARCH_SORT }"
