#!/usr/bin/env bash
# Achievements status filter contract (docs/100 B-58/B-94, docs/101).
#
# Builds the debug GDExtension if missing, imports once with the usual clean
# worktree retry, and runs `godot/achievements_filter_smoke.tscn` headless under
# a temp XDG_DATA_HOME so save/load never touches the developer's slots. It
# requires:
#   ACHIEVEMENTS_FILTER status=ok checks=<n> counts=1 filters=1 nomatch=1 empty=1 keyboard=1 pad=1 focus=1 claim=1 i18n=1 readonly=1
#
# Covers deterministic state-derived counts and localized chips, every filter
# (All/Earned/Claimed/Locked), no-match vs true-empty, keyboard/pad/Tab/arrow
# and focus restore, claim and claim-all semantics under filters, EN/DE and
# bounded a11y copy, RTL chip bounds/mirroring, photo/close behavior, and that
# filtering alone mutates no bridge store checksum or saved world bytes.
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

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT

set +e
OUTPUT="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 180s \
	"$GODOT_BIN" --headless --path "$ROOT/godot" res://achievements_filter_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Achievements filter smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^ACHIEVEMENTS_FILTER status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^ACHIEVEMENTS_FILTER\ status=ok\ checks=[0-9]+\ counts=1\ filters=1\ nomatch=1\ empty=1\ keyboard=1\ pad=1\ focus=1\ claim=1\ i18n=1\ readonly=1$ ]]; then
	echo "Achievements filter smoke contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

echo "ACHIEVEMENTS_FILTER_SMOKE status=ok"
