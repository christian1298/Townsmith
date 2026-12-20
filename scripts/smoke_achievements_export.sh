#!/usr/bin/env bash
# Achievements Copy / Export TSV contract (docs/57, docs/100 B-58, docs/101,
# docs/102).
#
# Builds the debug GDExtension if needed, imports once with the clean-worktree
# retry, and runs `godot/achievements_export_smoke.tscn` headless twice under
# an isolated temp XDG_DATA_HOME. It requires:
#   ACHIEVEMENTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 filter=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers exact EN/DE TSV, full deterministic model order independent of
# filter/sort/payload order, TSV escaping, `—` + explicit reasons for absent
# fields, closed/hidden/empty/unavailable/oversize/IO refusals, atomic `.tmp`
# overwrite and 1,024-row / 1 MiB caps, focusable Copy/Export with
# keyboard/pad/click/Ctrl+C, photo hide/refusal, bounded a11y, and unchanged
# store/save checksums.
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

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"

MARKER_RE='^ACHIEVEMENTS_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 filter=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'
PREV_MARKER=""
for run in 1 2; do
	set +e
	OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://achievements_export_smoke.tscn 2>&1)"
	GODOT_STATUS=$?
	set -e
	printf '%s\n' "$OUTPUT"
	if [[ $GODOT_STATUS -ne 0 ]]; then
		echo "Achievements export smoke failed: Godot exited with status $GODOT_STATUS (run $run)" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$OUTPUT"; then
		echo "Achievements export smoke failed: missing translation key (run $run)" >&2
		exit 1
	fi
	LINE="$(grep '^ACHIEVEMENTS_EXPORT status=' <<<"$OUTPUT" | tail -1 || true)"
	if [[ ! "$LINE" =~ $MARKER_RE ]]; then
		echo "Achievements export contract mismatch: ${LINE:-no marker} (run $run)" >&2
		exit 1
	fi
	if [[ -n "$PREV_MARKER" && "$LINE" != "$PREV_MARKER" ]]; then
		echo "Achievements export smoke non-deterministic: run1=$PREV_MARKER run2=$LINE" >&2
		exit 1
	fi
	PREV_MARKER="$LINE"
done

echo "ACHIEVEMENTS_EXPORT_SMOKE OK $PREV_MARKER"
