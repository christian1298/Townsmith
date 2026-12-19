#!/usr/bin/env bash
# Headless contract for the F1 Monthly budget breakdown Copy and Export
# actions.
#
# Runs the fixture scene with an isolated XDG_DATA_HOME and prints:
#   BUDGET_EXPORT status=ok checks=<n> copy=1 export=1 rows=1 contributors=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#   BUDGET_EXPORT_SMOKE status=ok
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
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
set +e
OUTPUT="$(XDG_DATA_HOME="$SMOKE_DIR/data" timeout 180s \
	"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
	res://budget_export_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Budget export smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
if grep -Fq '!base.ui.' <<<"$OUTPUT"; then
	echo "Budget export smoke failed: missing translation key" >&2
	exit 1
fi
LINE="$(grep '^BUDGET_EXPORT ' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$LINE" =~ ^BUDGET_EXPORT\ status=ok\ checks=[0-9]+\ copy=1\ export=1\ rows=1\ contributors=1\ empty=1\ bounds=1\ focus=1\ pad=1\ i18n=1\ readonly=1$ ]]; then
	echo "Budget export contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Budget export smoke failed: locale table is not green" >&2
	exit 1
fi
echo "BUDGET_EXPORT_SMOKE status=ok"
