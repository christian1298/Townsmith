#!/usr/bin/env bash
# Deterministic F1 Maintenance item sort contract (Default, Cost, Condition,
# Name) layered on the read-only maintenance section (docs/57 §5.12, docs/102).
#
# Builds the debug GDExtension when missing, imports once with the usual
# clean-worktree retry, and runs `godot/maintenance_sort_smoke.tscn` headless
# twice under an isolated temp XDG_DATA_HOME so no save/profile data touches the
# developer profile. It requires one identical marker per run:
#
#   MAINTENANCE_SORT status=ok checks=<n> cost=1 condition=1 name=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers exact Default order and Copy/Export bytes, Cost/Condition/Name orders,
# deterministic id/input tie-breakers, active-order export rows with unchanged
# summary, Sort focus/pad/keyboard/reset, empty/unavailable/hidden refusals,
# EN/DE/pseudo bounds, photo-mode hiding, and unchanged world checksums/saves.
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

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"

CONTRACT='^MAINTENANCE_SORT status=ok checks=[0-9]+ cost=1 condition=1 name=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1$'
PREV_LINE=""

for RUN in 1 2; do
	set +e
	OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://maintenance_sort_smoke.tscn 2>&1)"
	GODOT_STATUS=$?
	set -e
	printf '%s\n' "$OUTPUT"

	if [[ $GODOT_STATUS -ne 0 ]]; then
		echo "Maintenance sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$OUTPUT"; then
		echo "Maintenance sort smoke failed: missing translation key" >&2
		exit 1
	fi

	LINE="$(grep '^MAINTENANCE_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
	if [[ ! "$LINE" =~ $CONTRACT ]]; then
		echo "Maintenance sort smoke contract mismatch: ${LINE:-no marker}" >&2
		exit 1
	fi
	if [[ -n "$PREV_LINE" && "$LINE" != "$PREV_LINE" ]]; then
		echo "Maintenance sort smoke non-deterministic: '$PREV_LINE' != '$LINE'" >&2
		exit 1
	fi
	PREV_LINE="$LINE"
done

echo "MAINTENANCE_SORT_SMOKE OK ${PREV_LINE#MAINTENANCE_SORT }"
