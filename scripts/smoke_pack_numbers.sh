#!/usr/bin/env bash
# Per-language-pack number format smoke (docs/16 §11f, docs/100 B-127).
#
# Runs the pure headless contract with an isolated user data directory so the
# fixture packs never touch a real profile, settings file, or save:
#
#   PACK_NUMBERS status=ok checks=N default=1 custom=1 negative=1 invalid=1 fallback=1 remove=1 i18n=1 readonly=1
#   PACK_NUMBERS_SMOKE OK
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-pack-numbers.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

set +e
OUTPUT="$(timeout 60s env XDG_DATA_HOME="$TMP" "$GODOT_BIN" --headless --path "$ROOT/godot" \
	--script res://pack_numbers_smoke.gd 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Pack numbers smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^PACK_NUMBERS ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^PACK_NUMBERS\ status=ok\ checks=[0-9]+\ default=1\ custom=1\ negative=1\ invalid=1\ fallback=1\ remove=1\ i18n=1\ readonly=1$ ]]; then
	echo "Pack numbers contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "PACK_NUMBERS_SMOKE OK"
