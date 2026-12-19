#!/usr/bin/env bash
# RTL mirroring contract for the standalone developer mod/pack manager
# (docs/16 §11c, docs/06).
#
# The panel's developer text is English-only (GD-03), so this smoke drives
# direction through isolated language packs (`ar` explicit RTL, `fr` explicit
# LTR) instead of inventing localized keys. Builds the debug GDExtension when
# missing, imports once with the usual clean-worktree retry, and runs the real
# headless `mod_manager.tscn` path under an isolated XDG_DATA_HOME and an
# isolated config path under /tmp/opencode. Never touches the real mods.cfg.
#
# Requires:
#   RTL_MOD_MANAGER status=ok checks=<n> en=1 rtl=1 values=1 mirror=1 \
#     focus=1 selection=1 mismatch=1 restore=1 i18n=1
# and prints RTL_MOD_MANAGER_SMOKE OK.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "Building debug GDExtension..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_ROOT="${TMPDIR:-/tmp/opencode}"
mkdir -p "$TMP_ROOT"
SMOKE_DIR="$(mktemp -d "$TMP_ROOT/townsmith-rtl-mod-manager.XXXXXX")"
trap 'rm -rf "$SMOKE_DIR"' EXIT

PACKS_JSON="$ROOT/godot/tests/mod_manager/packs.json"
MODS_CFG="$SMOKE_DIR/mods.cfg"

set +e
OUTPUT="$(LC_ALL=C LANG=C XDG_DATA_HOME="$SMOKE_DIR/xdg" timeout 180s \
	"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
	res://rtl_mod_manager_smoke.tscn -- \
	--mods-json "$PACKS_JSON" --mods-cfg "$MODS_CFG" 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "RTL mod manager smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$OUTPUT"; then
	echo "RTL mod manager smoke failed: script error or parse error in output" >&2
	exit 1
fi

LINE="$(grep '^RTL_MOD_MANAGER status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^RTL_MOD_MANAGER\ status=ok\ checks=[0-9]+\ en=1\ rtl=1\ values=1\ mirror=1\ focus=1\ selection=1\ mismatch=1\ restore=1\ i18n=1$ ]]; then
	echo "RTL mod manager smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "$LINE"
echo "RTL_MOD_MANAGER_SMOKE OK"
