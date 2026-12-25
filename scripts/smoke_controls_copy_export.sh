#!/usr/bin/env bash
# Headless contract for the pause controls reference's Copy and Export
# actions (docs/102 §2.2, docs/100 F-3c).
#
# Runs with a fixed 60 fps clock and an isolated XDG_DATA_HOME plus injected
# export directory so nothing touches the developer profile, then prints:
#
#   CONTROLS_COPY_EXPORT status=ok checks=<n> copy=1 export=1 filter=1 empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1
#
# Covers full/filtered copy and atomic deterministic TSV export with localized
# summary/header/counts, pad-column variation, TSV escaping and bounds,
# empty/no-match/oversize/failure refusals, clipboard-unavailable fallback and
# live announcements, keyboard/pad/focus ring and Ctrl+C, EN/DE/pseudo bounds,
# RTL layout, and unchanged bindings, InputMap, settings, and pause state.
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
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
set +e
OUTPUT="$(XDG_DATA_HOME="$SMOKE_DIR/data" timeout 60s \
	"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
	res://controls_copy_export_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Controls copy/export smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^CONTROLS_COPY_EXPORT ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^CONTROLS_COPY_EXPORT\ status=ok\ checks=[0-9]+\ copy=1\ export=1\ filter=1\ empty=1\ nomatch=1\ pad=1\ focus=1\ i18n=1\ readonly=1$ ]]; then
	echo "Controls copy/export contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
echo "CONTROLS_COPY_EXPORT_SMOKE status=ok"
