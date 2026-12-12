#!/usr/bin/env bash
# Startup language-pack discovery smoke (docs/16 §11, docs/97 Wave 78).
#
# The pack has to exist before the process boots, so this script redirects
# XDG_DATA_HOME to a fresh temp directory, writes the pack into the resulting
# `user://languages/`, and only then launches the headless scene. Nothing in
# the scene calls `set_language_pack_dir()` before the first-frame assertions.
#
# Contract:
#   PACK_DISCOVERY status=ok startup=1 idempotent=1 fallback=1 removed=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
EXPECTED='^PACK_DISCOVERY status=ok startup=1 idempotent=1 fallback=1 removed=1$'

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

# Godot derives the user data root from `config/name` unless the project opts
# into a custom directory (it does not). Read the checked-in name so this
# script cannot drift from project.godot.
PROJECT_NAME="$(sed -n 's/^config\/name="\(.*\)"$/\1/p' "$ROOT/godot/project.godot" | head -1)"
if [[ -z "$PROJECT_NAME" ]]; then
	echo "Pack discovery smoke failed: could not read config/name from godot/project.godot" >&2
	exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-pack-discovery.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
LANG_DIR="$TMP/godot/app_userdata/$PROJECT_NAME/languages"
mkdir -p "$LANG_DIR"
cat > "$LANG_DIR/fr.json" <<'JSON'
{
  "code": "fr",
  "name": "Français",
  "version": 1,
  "keys": {
    "base.ui.menu.title": "Villeforge",
    "base.ui.menu.settings.language": "Langue"
  }
}
JSON

set +e
OUTPUT="$(timeout 60s env XDG_DATA_HOME="$TMP" "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://pack_discovery_smoke.tscn -- --pack-discovery-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Pack discovery smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^PACK_DISCOVERY ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ $EXPECTED ]]; then
	echo "Pack discovery contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "PACK_DISCOVERY_SMOKE status=ok"
