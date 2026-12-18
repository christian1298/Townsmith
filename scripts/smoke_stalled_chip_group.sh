#!/usr/bin/env bash
# Headless smoke for grouped stalled-construction chip copy (docs/100 B-132,
# docs/101, docs/102).
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), and runs `godot/stalled_chip_group_smoke.tscn` headless.
# It requires: unchanged small-count copy for the real bridge fixture, compact
# locale-grouped large-count chip/button copy with a bounded overflow summary,
# deterministic cycling/wrap and index clamping when counts change, bounded
# chip/action/live-region strings, construction preference/photo/pad behavior,
# EN/DE copy, and unchanged store checksums.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 300s "$GODOT_BIN" --headless --path "$ROOT/godot" res://stalled_chip_group_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Stalled chip group smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^STALLED_CHIP_GROUP status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Stalled chip group smoke failed: no STALLED_CHIP_GROUP marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^STALLED_CHIP_GROUP\ status=ok\ checks=[0-9]+\ small=1\ large=1\ cycle=1\ clamp=1\ bounded=1\ pref=1\ photo=1\ pad=1\ readonly=1\ i18n=1$ ]]; then
	echo "Stalled chip group smoke contract mismatch: $LINE" >&2
	exit 1
fi

if ! grep -qx 'STALLED_CHIP_GROUP_SMOKE status=ok' <<<"$OUTPUT"; then
	echo "Stalled chip group smoke failed: no STALLED_CHIP_GROUP_SMOKE status=ok marker" >&2
	exit 1
fi

echo "STALLED_CHIP_GROUP_SMOKE OK"
