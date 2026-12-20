#!/usr/bin/env bash
# Headless contract for the F1 Resources & production live site filter.
# Runs the deterministic panel/world fixture headless and verifies the marker
# plus the EN/DE locale table.
#
# Success:
#   PRODUCTION_FILTER status=ok checks=<n> match=1 sites=1 empty=1 nomatch=1 clear=1 overflow=1 focus=1 sort=1 keys=1 pad=1 i18n=1 readonly=1
#   PRODUCTION_FILTER_SMOKE status=ok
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

CONTRACT='^PRODUCTION_FILTER status=ok checks=[0-9]+ match=1 sites=1 empty=1 nomatch=1 clear=1 overflow=1 focus=1 sort=1 keys=1 pad=1 i18n=1 readonly=1$'

set +e
OUTPUT="$(timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://production_filter_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Production filter smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
if grep -Fq '!base.ui.' <<<"$OUTPUT"; then
	echo "Production filter smoke failed: missing translation key" >&2
	exit 1
fi
MARKER="$(grep '^PRODUCTION_FILTER status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ ! "$MARKER" =~ $CONTRACT ]]; then
	echo "Production filter smoke failed: marker missing or contract mismatch: ${MARKER:-none}" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Production filter smoke failed: locale table is not green" >&2
	exit 1
fi

echo "PRODUCTION_FILTER_SMOKE status=ok"
