#!/usr/bin/env bash
# Headless contract for the in-editor controls help live filter (docs/98 §11).
#
# Boots the real editor.tscn under an isolated XDG_DATA_HOME and drives the
# real editor_help.gd filter through action/key/group matches, live filtering,
# counts/no-match, Clear, two-step Esc/B, focus ring/pad, typed-key isolation,
# EN/DE/pseudo bounds, RTL mirroring, footer actions, and no state mutation.
#
# Prints:
#   EDITOR_HELP_FILTER status=ok checks=<n> filter=1 key=1 action=1 group=1 clear=1 nomatch=1 esc=1 pad=1 a11y=1 i18n=1 readonly=1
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
# Godot 4.7 can abort the very first headless import while creating the
# project cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT
set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 120s "$GODOT_BIN" --headless \
	--fixed-fps 60 --path "$ROOT/godot" res://editor_help_filter_smoke.tscn \
	-- --editor-help-filter-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Editor help filter smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep "EDITOR_HELP_FILTER " <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^EDITOR_HELP_FILTER\ status=ok\ checks=[0-9]+\ filter=1\ key=1\ action=1\ group=1\ clear=1\ nomatch=1\ esc=1\ pad=1\ a11y=1\ i18n=1\ readonly=1$ ]]; then
	echo "Editor help filter contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "EDITOR_HELP_FILTER_SMOKE status=ok"
