#!/usr/bin/env bash
# Headless contract for pack-to-pack requirements in the mod manager (docs/06).
#
# Drives the real mod-manager panel with the four-pack requires fixture and an
# isolated mods.cfg: transitive closure and auto-enabled packs, missing and
# version-incompatible requirements, cycles/self, a base no-op, persisted
# closure, the required-pack disable prompt, and the D-034 identity refusal
# when the closure grows beyond the recorded pack.
#
# Prints exactly one marker:
#   MOD_REQUIRES status=ok checks=<n> closure=1 missing=1 version=1 cycle=1 disable=1 identity=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	echo "MOD_REQUIRES_SMOKE status=error step=godot"
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-mod-requires.XXXXXX")"
trap 'rm -rf "$SMOKE_DIR"' EXIT

PACKS_JSON="$ROOT/godot/tests/mod_manager/packs_requires.json"
MODS_CFG="$SMOKE_DIR/mods.cfg"

set +e
OUTPUT="$(
	timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://mod_requires_smoke.tscn -- \
		--mods-json "$PACKS_JSON" --mods-cfg "$MODS_CFG" \
		--live-pack-cfg "$SMOKE_DIR/live_pack.cfg" 2>&1
)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $STATUS -ne 0 ]]; then
	echo "Mod requires smoke failed: Godot exited with $STATUS" >&2
	exit 1
fi
if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$OUTPUT"; then
	echo "Mod requires smoke failed: Godot reported a script error" >&2
	exit 1
fi

CONTRACT='^MOD_REQUIRES status=ok checks=[0-9]+ closure=1 missing=1 version=1 cycle=1 disable=1 identity=1$'
COUNT="$(grep -c -E "$CONTRACT" <<<"$OUTPUT" || true)"
if [[ "$COUNT" != "1" ]]; then
	echo "Mod requires smoke failed: expected exactly one marker, got $COUNT" >&2
	grep -E '^MOD_REQUIRES' <<<"$OUTPUT" >&2 || true
	exit 1
fi

echo "MOD_REQUIRES_SMOKE status=ok"
