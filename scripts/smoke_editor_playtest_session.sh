#!/usr/bin/env bash
# Editor playtest session wrapper smoke (docs/98 §24).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1 && [[ ! -x "$GODOT_BIN" ]]; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/editor-playtest-session.XXXXXX")"
trap 'rm -rf "$TMP_ROOT"' EXIT
OUT_DIR="$TMP_ROOT/session"

set +e
OUTPUT="$(GODOT="$GODOT_BIN" timeout 120s "$ROOT/scripts/editor_playtest_session.sh" --smoke "$OUT_DIR" 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $STATUS -ne 0 ]]; then
	echo "Editor playtest session smoke failed: wrapper exit $STATUS" >&2
	exit 1
fi
if [[ ! -f "$OUT_DIR/godot.log" ]]; then
	echo "Editor playtest session smoke failed: missing godot.log" >&2
	exit 1
fi
if ! grep -qE '^EDITOR_PLAYTEST status=ok actions=[0-9]+ duration_s=[0-9.]+ path=.+$' "$OUT_DIR/godot.log"; then
	echo "Editor playtest session smoke failed: missing EDITOR_PLAYTEST marker" >&2
	exit 1
fi
if [[ ! -s "$OUT_DIR/editor_metrics.json" ]]; then
	echo "Editor playtest session smoke failed: missing editor_metrics.json" >&2
	exit 1
fi
if [[ ! -s "$OUT_DIR/editor_session.md" ]]; then
	echo "Editor playtest session smoke failed: missing editor_session.md" >&2
	exit 1
fi
if ! grep -q '^# Townsmith editor playtest session$' "$OUT_DIR/editor_session.md"; then
	echo "Editor playtest session smoke failed: editor_session.md heading" >&2
	exit 1
fi
if ! grep -qF "EDITOR_PLAYTEST_SESSION status=ok dir=$OUT_DIR actions=" <<<"$OUTPUT"; then
	echo "Editor playtest session smoke failed: wrapper summary marker" >&2
	exit 1
fi

echo "EDITOR_PLAYTEST_SESSION_SMOKE status=ok"
