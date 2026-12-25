#!/usr/bin/env bash
# Deterministic sort contract for the F1 Season & weather section (docs/57
# §5.14, docs/102).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, runs `godot/season_sort_smoke.tscn` headless twice under isolated
# temp XDG_DATA_HOME directories, and requires the same pinned marker both
# times:
#   SEASON_SORT status=ok checks=<n> day=1 weather=1 intensity=1 effect=1 heat=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers Default legacy order/bytes, Day/Weather/Intensity/Construction
# effect/Heating demand modes, numeric-aware comparison, stable day/kind/
# offset tie-breakers, shared display/a11y/expansion/export order, refusal in
# empty states, focus/pad/keyboard cycling, reveal reset, Reduced motion,
# photo-mode hiding, EN/DE + pseudo bounds, and readonly no-write.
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

CONTRACT='^SEASON_SORT status=ok checks=[0-9]+ day=1 weather=1 intensity=1 effect=1 heat=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1$'
PREV_MARKER=""
for RUN in 1 2; do
	DATA_DIR="$SMOKE_DIR/data_$RUN"
	mkdir -p "$DATA_DIR"
	set +e
	OUTPUT="$(XDG_DATA_HOME="$DATA_DIR" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://season_sort_smoke.tscn 2>&1)"
	GODOT_STATUS=$?
	set -e
	printf '%s\n' "$OUTPUT"

	if [[ $GODOT_STATUS -ne 0 ]]; then
		echo "Season sort smoke failed: Godot exited with status $GODOT_STATUS" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$OUTPUT"; then
		echo "Season sort smoke failed: missing translation key" >&2
		exit 1
	fi
	MARKER="$(grep '^SEASON_SORT status=' <<<"$OUTPUT" | tail -1 || true)"
	if [[ -z "$MARKER" || ! "$MARKER" =~ $CONTRACT ]]; then
		echo "Season sort smoke contract mismatch: ${MARKER:-no marker}" >&2
		exit 1
	fi
	if [[ -n "$PREV_MARKER" && "$MARKER" != "$PREV_MARKER" ]]; then
		echo "Season sort smoke non-deterministic: '$PREV_MARKER' != '$MARKER'" >&2
		exit 1
	fi
	PREV_MARKER="$MARKER"
done

echo "SEASON_SORT_SMOKE OK ${PREV_MARKER#SEASON_SORT }"
