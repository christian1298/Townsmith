#!/usr/bin/env bash
# Headless smoke for stalled-construction hints (docs/100 B-35/B-86, docs/101).
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), and runs `godot/stalled_sites_smoke.tscn` headless.
# It requires: no line before the threshold, one line per stalled site after
# it, no repeat while the stall lasts, a resume that clears the episode and
# lets a later stall announce again, completion and a removed site clearing
# the tracker, the construction preference silencing the toast while the chip
# still counts, a focus anchor that flies the camera to the site, EN/DE text,
# and unchanged placement/construction checksums. The actionable chip contract
# additionally requires click/focusable cycling in id order with wrap, the
# polite live hint, a zero-site no-op, photo-mode hide/disable, pad dispatch,
# Reduced-motion instant camera focus, and unchanged store checksums.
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
OUTPUT="$(timeout 300s "$GODOT_BIN" --headless --path "$ROOT/godot" res://stalled_sites_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Stalled sites smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^STALLED_SITES status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Stalled sites smoke failed: no STALLED_SITES marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^STALLED_SITES\ status=ok\ checks=[0-9]+\ detect=1\ dedupe=1\ resume=1\ clear=1\ pref=1\ focus=1\ i18n=1$ ]]; then
	echo "Stalled sites smoke contract mismatch: $LINE" >&2
	exit 1
fi

if ! grep -qx 'STALLED_SITES_SMOKE status=ok' <<<"$OUTPUT"; then
	echo "Stalled sites smoke failed: no STALLED_SITES_SMOKE status=ok marker" >&2
	exit 1
fi

CHIP_LINE="$(grep '^STALLED_CHIP status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$CHIP_LINE" ]]; then
	echo "Stalled sites smoke failed: no STALLED_CHIP marker" >&2
	exit 1
fi
if [[ ! "$CHIP_LINE" =~ ^STALLED_CHIP\ status=ok\ checks=[0-9]+\ click=1\ cycle=1\ wrap=1\ zero=1\ focus=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
	echo "Stalled chip smoke contract mismatch: $CHIP_LINE" >&2
	exit 1
fi

if ! grep -qx 'STALLED_CHIP_SMOKE status=ok' <<<"$OUTPUT"; then
	echo "Stalled sites smoke failed: no STALLED_CHIP_SMOKE status=ok marker" >&2
	exit 1
fi

echo "STALLED_SITES_SMOKE OK"
echo "STALLED_CHIP_SMOKE OK"
