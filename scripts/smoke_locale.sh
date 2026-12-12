#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
CHECK_OUTPUT="$("$ROOT/scripts/check_locale.sh")"
if ! grep -qE '^LOCALE_CHECK editor=[0-9]+ world=[0-9]+ content=34 missing_de=0 status=ok$' <<<"$CHECK_OUTPUT"; then
	printf '%s\n' "$CHECK_OUTPUT" >&2
	echo "Locale smoke failed: static EN/DE parity or missing_de count is not clean" >&2
	exit 1
fi
printf '%s\n' "$CHECK_OUTPUT" | grep '^LOCALE_CHECK editor='

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" res://editor.tscn -- --locale-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Locale smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep "LOCALE_SMOKE " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Locale smoke failed: no marker" >&2
	exit 1
fi
KEYS="$(sed -n 's/.*keys=\([0-9][0-9]*\).*/\1/p' <<<"$LINE")"
STATUS="$(sed -n 's/.*status=\([a-z_]*\).*/\1/p' <<<"$LINE")"
if [[ -z "$KEYS" || "$KEYS" -lt 335 || "$STATUS" != "ok" ]]; then
	echo "Locale smoke contract mismatch: $LINE" >&2
	exit 1
fi
