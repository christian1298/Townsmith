#!/usr/bin/env bash
# Headless smoke for the combined world+editor playtest wrapper (docs/100).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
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

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
set +e
OUTPUT="$("$ROOT/scripts/full_playtest_session.sh" --smoke "$TMP/session" 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $STATUS -ne 0 ]]; then
	echo "Combined playtest smoke failed: wrapper exited $STATUS" >&2
	exit 1
fi
if ! grep -qE '^FULL_PLAYTEST_SESSION status=ok dir=.* world=ok editor=ok$' <<<"$OUTPUT"; then
	echo "Combined playtest smoke failed: marker mismatch" >&2
	exit 1
fi
for path in \
	session_index.md world/playtest_session.json world/playtest_session.md world/godot.log \
	editor/editor_metrics.json editor/editor_session.md editor/godot.log; do
	if [[ ! -s "$TMP/session/$path" ]]; then
		echo "Combined playtest smoke failed: missing $path" >&2
		exit 1
	fi
done
for heading in '# Townsmith combined playtest session' '## Capture status' '## Files' '## Bug report skeleton'; do
	if ! grep -qF "$heading" "$TMP/session/session_index.md"; then
		echo "Combined playtest smoke failed: missing heading '$heading'" >&2
		exit 1
	fi
done
if grep -qF "$ROOT" "$TMP/session/session_index.md"; then
	echo "Combined playtest smoke failed: absolute repo path leaked into index" >&2
	exit 1
fi
if ! grep -qE '^PLAYTEST_PROBE .*status=ok' "$TMP/session/world.log"; then
	echo "Combined playtest smoke failed: world marker missing" >&2
	exit 1
fi
if ! grep -qE '^EDITOR_PLAYTEST_SESSION status=ok' "$TMP/session/editor.log"; then
	echo "Combined playtest smoke failed: editor marker missing" >&2
	exit 1
fi
echo "FULL_PLAYTEST_SESSION_SMOKE status=ok"
