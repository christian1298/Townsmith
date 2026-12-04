#!/usr/bin/env bash
# Headless deterministic smoke for the M0 campaign objective state machine.
#
# Runs `godot/campaign_smoke.tscn` once headless and requires exactly one
# `CAMPAIGN status=ok checks=8 completed=5 done=true` line. The logic lives in
# `godot/campaign.gd` as a pure `RefCounted` (no scene tree, bridge, RNG, wall
# clock, or file writes), so the marker is stable across runs.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
MARKER='^CAMPAIGN status=ok checks=8 completed=5 done=true$'

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

SMOKE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith_campaign.XXXXXX")"
trap 'rm -rf "$SMOKE_DIR"' EXIT

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

LOG="$SMOKE_DIR/run.log"
STATUS=0
set +e
timeout 120s env -u DISPLAY -u WAYLAND_DISPLAY \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://campaign_smoke.tscn >"$LOG" 2>&1
STATUS=$?
set -e

if [[ $STATUS -ne 0 ]]; then
	cat "$LOG" >&2
	echo "Campaign smoke failed: Godot exited with status $STATUS" >&2
	exit 1
fi

MATCHES="$(grep -cE "$MARKER" "$LOG" || true)"
if [[ "$MATCHES" -ne 1 ]]; then
	cat "$LOG" >&2
	echo "Campaign smoke failed: expected exactly one CAMPAIGN marker, found $MATCHES" >&2
	exit 1
fi

if grep -q '^CAMPAIGN_FAIL ' "$LOG"; then
	cat "$LOG" >&2
	echo "Campaign smoke failed: reported a failed check" >&2
	exit 1
fi

echo "CAMPAIGN_SMOKE status=ok checks=8"
