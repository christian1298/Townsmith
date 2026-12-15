#!/usr/bin/env bash
# Headless upgraded-building visual contract (docs/100 B-63, docs/17).
#
# Runs the real world scene twice in isolated data directories: places and
# completes a building, captures the tier-0 visual signature, applies tier 1
# through the detail card/world handler, asserts the silhouette/palette/marker
# changes, survives save/load, restores via bulldoze undo and tier-0 reload,
# exercises pad/keyboard, EN/DE labels, and the two runs match byte-for-byte.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if [[ ! -d "$ROOT/godot/.godot" ]] \
	|| ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

run_once() {
	local xdg
	xdg="$(mktemp -d)"
	local output status
	set +e
	output="$(XDG_DATA_HOME="$xdg" timeout 300s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" res://upgrade_visuals_smoke.tscn 2>&1)"
	status=$?
	set -e
	rm -rf "$xdg"
	if [[ $status -ne 0 ]]; then
		printf '%s\n' "$output" >&2
		echo "Upgrade visuals smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	printf '%s' "$output"
}

OUTPUT1="$(run_once)"
OUTPUT2="$(run_once)"

LINE1="$(grep -E '^UPGRADE_VISUALS ' <<<"$OUTPUT1" | tail -1 || true)"
LINE2="$(grep -E '^UPGRADE_VISUALS ' <<<"$OUTPUT2" | tail -1 || true)"
if [[ ! "$LINE1" =~ ^UPGRADE_VISUALS\ status=ok\ checks=[0-9]+\ base=1\ tier1=1\ height=1\ persist=1\ pad=1\ i18n=1$ ]]; then
	printf '%s\n' "$OUTPUT1" | tail -40
	echo "Upgrade visuals smoke contract mismatch (run 1): ${LINE1:-no marker}" >&2
	exit 1
fi
if [[ "$LINE2" != "$LINE1" ]]; then
	echo "Upgrade visuals smoke non-deterministic marker: run1=$LINE1 run2=$LINE2" >&2
	exit 1
fi
SIG1="$(grep -E '^UPGRADE_VISUALS_SIG ' <<<"$OUTPUT1" | tail -1 || true)"
SIG2="$(grep -E '^UPGRADE_VISUALS_SIG ' <<<"$OUTPUT2" | tail -1 || true)"
if [[ -z "$SIG1" || "$SIG1" != "$SIG2" ]]; then
	echo "Upgrade visuals smoke non-deterministic signature: run1=${SIG1:-none} run2=${SIG2:-none}" >&2
	exit 1
fi
for output in "$OUTPUT1" "$OUTPUT2"; do
	if ! grep -qE '^UPGRADE_VISUALS_SMOKE status=ok$' <<<"$output"; then
		echo "Upgrade visuals smoke missing UPGRADE_VISUALS_SMOKE status=ok" >&2
		exit 1
	fi
done
echo "$LINE1"
echo "$SIG1"
echo "UPGRADE_VISUALS_SMOKE status=ok"
