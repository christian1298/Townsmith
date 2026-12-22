#!/usr/bin/env bash
# Deterministic F1 Happiness breakdown Sort contract (Default, Contribution,
# Weight, Name, Status) layered on the read-only factor section (docs/57
# §5.14, docs/102).
#
# Builds the debug GDExtension, imports once with the clean-worktree retry,
# runs `godot/happiness_sort_smoke.tscn` headless twice under an isolated temp
# XDG_DATA_HOME so save files never touch the developer profile, requires the
# same pinned marker both times, and checks the EN/DE locale table.
#
# Success:
#   HAPPINESS_SORT status=ok checks=<n> default=1 contribution=1 weight=1 name=1 status=1 tie=1 summary=1 export=1 focus=1 pad=1 i18n=1 readonly=1
#   HAPPINESS_SORT_SMOKE OK <marker>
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

CONTRACT='^HAPPINESS_SORT status=ok checks=[0-9]+ default=1 contribution=1 weight=1 name=1 status=1 tie=1 summary=1 export=1 focus=1 pad=1 i18n=1 readonly=1$'

PREV_LINE=""
for RUN in 1 2; do
	set +e
	OUTPUT="$(timeout 240s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://happiness_sort_smoke.tscn 2>&1)"
	GODOT_STATUS=$?
	set -e
	printf '%s\n' "$OUTPUT"

	if [[ $GODOT_STATUS -ne 0 ]]; then
		echo "Happiness sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$OUTPUT"; then
		echo "Happiness sort smoke failed: missing translation key" >&2
		exit 1
	fi

	LINE="$(grep '^HAPPINESS_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
	if [[ ! "$LINE" =~ $CONTRACT ]]; then
		echo "Happiness sort smoke contract mismatch: ${LINE:-no marker}" >&2
		exit 1
	fi
	if [[ -n "$PREV_LINE" && "$LINE" != "$PREV_LINE" ]]; then
		echo "Happiness sort smoke non-deterministic: '$PREV_LINE' != '$LINE'" >&2
		exit 1
	fi
	PREV_LINE="$LINE"
done

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Happiness sort smoke failed: locale table is not green" >&2
	exit 1
fi

echo "HAPPINESS_SORT_SMOKE OK ${PREV_LINE#HAPPINESS_SORT }"
