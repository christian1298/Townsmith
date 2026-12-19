#!/usr/bin/env bash
# Safe local profile rename smoke (docs/102).
#
# Runs the real main-menu scene under an isolated XDG_DATA_HOME and proves the
# profile picker's Rename flow: target cycle, validation/refusals, Cancel-first
# confirmation, atomic directory move with byte-identical files, preference
# rules, immediate list/target/focus refresh, keyboard/pad focus, EN/DE/pseudo,
# a11y, and that saves/settings/default legacy files stay untouched.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
MARKER='^PROFILE_RENAME status=ok checks=[0-9]+ success=1 cancel=1 refuse=1 preserve=1 list=1 focus=1 pad=1 i18n=1 readonly=1$'

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
# Godot 4.7 can abort the first headless import in a clean worktree. Retry once.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT
DATA_HOME="$TMP_ROOT/data"
mkdir -p "$DATA_HOME"

set +e
OUTPUT="$(
	TOWNSMITH_PROFILE= XDG_DATA_HOME="$DATA_HOME" \
		timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		-s res://profile_rename_smoke.gd -- --profile-rename-smoke 2>&1
)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT" >&2
if [[ $STATUS -ne 0 ]]; then
	echo "Profile rename smoke failed: Godot exited with status $STATUS" >&2
	exit 1
fi
LINE="$(grep '^PROFILE_RENAME ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ $MARKER ]]; then
	echo "Profile rename contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
printf '%s\n' "$LINE"
echo "PROFILE_RENAME_SMOKE status=ok"
