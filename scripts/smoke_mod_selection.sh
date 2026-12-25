#!/usr/bin/env bash
# Headless contract for the local single-player pack selection (docs/101).
#
# Drives the real mod-manager panel with the two-pack fixture and an isolated
# mods.cfg: toggling, persistence, unknown-id tolerance, reset, the saved-world
# mismatch refusal, and the multiplayer server-authority copy.
#
# Prints exactly one marker:
#   MOD_SELECTION status=ok checks=<n> toggle=1 persist=1 apply=1 reset=1 mismatch=1 deny=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	echo "MOD_SELECTION_SMOKE status=error step=godot"
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-mod-selection.XXXXXX")"
trap 'rm -rf "$SMOKE_DIR"' EXIT

PACKS_JSON="$ROOT/godot/tests/mod_manager/packs.json"
MODS_CFG="$SMOKE_DIR/mods.cfg"

set +e
OUTPUT="$(
	timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://mod_selection_smoke.tscn -- \
		--mods-json "$PACKS_JSON" --mods-cfg "$MODS_CFG" \
		--live-pack-cfg "$SMOKE_DIR/live_pack.cfg" 2>&1
)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $STATUS -ne 0 ]]; then
	echo "Mod selection smoke failed: Godot exited with $STATUS" >&2
	exit 1
fi
if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$OUTPUT"; then
	echo "Mod selection smoke failed: Godot reported a script error" >&2
	exit 1
fi

CONTRACT='^MOD_SELECTION status=ok checks=35 toggle=1 persist=1 apply=1 reset=1 mismatch=1 deny=1$'
COUNT="$(grep -c -E "$CONTRACT" <<<"$OUTPUT" || true)"
if [[ "$COUNT" != "1" ]]; then
	echo "Mod selection smoke failed: expected exactly one marker, got $COUNT" >&2
	grep -E '^MOD_SELECTION' <<<"$OUTPUT" >&2 || true
	exit 1
fi

echo "MOD_SELECTION_SMOKE status=ok"
