#!/usr/bin/env bash
# Per-language-pack date/clock format smoke (docs/16 §11g).
#
# Runs the pure headless contract with an isolated user data directory so the
# fixture packs never touch a real profile, settings file, or save:
#
#   PACK_DATES status=ok checks=N default=1 override=1 reject=1 hud=1 rtl=1 i18n=1
#   PACK_DATES_SMOKE OK
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# Godot derives the user data root from `config/name`; preinstall the startup
# discovery fixture before boot so the first `WorldI18n.new()` sees it without
# any directory override, mirroring `smoke_pack_discovery.sh`.
PROJECT_NAME="$(sed -n 's/^config\/name="\(.*\)"$/\1/p' "$ROOT/godot/project.godot" | head -1)"
if [[ -z "$PROJECT_NAME" ]]; then
	echo "Pack dates smoke failed: could not read config/name from godot/project.godot" >&2
	exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-pack-dates.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
DISCOVERY_DIR="$TMP/godot/app_userdata/$PROJECT_NAME/languages"
mkdir -p "$DISCOVERY_DIR"
cat > "$DISCOVERY_DIR/fr.json" <<'JSON'
{
  "code": "fr",
  "name": "Français",
  "formats": {"time": "{hour}.{minute}"},
  "keys": {"base.ui.menu.title": "Villeforge découverte"}
}
JSON

set +e
OUTPUT="$(timeout 90s env XDG_DATA_HOME="$TMP" "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://pack_dates_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Pack dates smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^PACK_DATES ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^PACK_DATES\ status=ok\ checks=[0-9]+\ default=1\ override=1\ reject=1\ hud=1\ rtl=1\ i18n=1$ ]]; then
	echo "Pack dates contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
if ! grep -q "formats.time:unknown_token; date/time formatting falls back to the locale default" <<<"$OUTPUT"; then
	echo "Pack dates smoke failed: missing invalid-format warning" >&2
	exit 1
fi
echo "PACK_DATES_SMOKE OK"
