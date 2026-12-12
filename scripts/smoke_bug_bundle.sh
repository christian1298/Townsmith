#!/usr/bin/env bash
# Headless contract for the in-game local bug-report bundle (docs/107 §8).
#
# Drives the real writer and the real pause-menu Report a problem modal with
# isolated fixtures under `user://bug_bundle_smoke`: expected files, secret and
# home-path redaction, Off/Ask/Always consent, the 64 MiB save bound, the pad
# path, byte-stable manifests apart from the timestamp, and partial cleanup.
#
#   BUG_BUNDLE status=ok checks=<n> write=1 manifest=1 redact=1 consent=1 \
#     bounds=1 pad=1 stable=1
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

# Godot 4.7 can abort the first headless import in a clean worktree.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	-s res://bug_bundle_smoke.gd -- --bug-bundle-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Bug bundle smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^BUG_BUNDLE status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^BUG_BUNDLE\ status=ok\ checks=[0-9]+\ write=1\ manifest=1\ redact=1\ consent=1\ bounds=1\ pad=1\ stable=1$ ]]; then
	echo "Bug bundle contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "BUG_BUNDLE_SMOKE status=ok"
