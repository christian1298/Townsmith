#!/usr/bin/env bash
# Headless placement-time coverage radius preview contract (docs/100 B-100,
# docs/101).
#
# Builds the debug GDExtension, imports once with the clean-worktree retry,
# then runs `godot/radius_preview_smoke.tscn` headless under a temp
# XDG_DATA_HOME. The fixture city has a road plus completed Cottage and
# Workshop; the smoke checks the exact bridge service/utility table radius,
# hidden no-effect blueprint, valid ring/markers/hint, invalid red ring with
# reason, cancel/photo/pause hides and restores, EN/DE, static no-pulse, and
# unchanged checksums.
#
# Success:
#   RADIUS_PREVIEW status=ok checks=<n> ring=1 radius=1 served=1 none=1 invalid=1 cancel=1 readonly=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://radius_preview_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Radius preview smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
if grep -Fq '!base.ui.' <<<"$OUTPUT"; then
	echo "Radius preview smoke failed: missing translation key" >&2
	exit 1
fi

LINE="$(grep '^RADIUS_PREVIEW status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^RADIUS_PREVIEW\ status=ok\ checks=[0-9]+\ ring=1\ radius=1\ served=1\ none=1\ invalid=1\ cancel=1\ readonly=1\ i18n=1$ ]]; then
	echo "Radius preview contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "RADIUS_PREVIEW_SMOKE status=ok"
