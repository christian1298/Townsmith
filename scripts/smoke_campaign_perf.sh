#!/usr/bin/env bash
# Headless campaign frame-time evidence probe (docs/94 §19).
#
# Runs the world scene with `--campaign-perf-smoke`: campaign mode, first
# derived tutorial state, then 240 sampled frames of the engine process-time
# monitor. The measured values vary by machine, so this script only checks the
# marker shape. It is evidence for a playtest record, not a CI gate, and it is
# deliberately not part of `scripts/smoke_m0.sh`.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	echo "CAMPAIGN_PERF_SMOKE status=error step=godot"
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://world_placement.tscn -- --campaign-perf-smoke 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $STATUS -ne 0 ]]; then
	echo "Campaign perf smoke failed: Godot exited with $STATUS" >&2
	exit 1
fi

COUNT="$(grep -cE '^CAMPAIGN_PERF frames=240 avg_ms=[0-9]+\.[0-9]{3} p95_ms=[0-9]+\.[0-9]{3} status=ok checks=[0-9]+$' <<<"$OUTPUT" || true)"
if [[ "$COUNT" != "1" ]]; then
	echo "Campaign perf smoke failed: expected exactly one CAMPAIGN_PERF marker, got $COUNT" >&2
	exit 1
fi

echo "CAMPAIGN_PERF_SMOKE status=ok"
