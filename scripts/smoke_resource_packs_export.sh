#!/usr/bin/env bash
# Resource-pack Copy / Export TSV contract (docs/06 §6.0).
#
# Runs `godot/resource_packs_export_smoke.tscn` headless twice under isolated
# temp XDG_DATA_HOME directories and requires identical markers:
#
#   RESOURCE_PACKS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#
# It proves every modeled pack row (fixture stack: alpha, beta, escaping,
# ghost, tiles) exports in deterministic ID order independent of stack order,
# list selection, and scroll; localized EN/DE header, summary, and Missing
# reasons; TSV escaping for tabs/newlines/carriage returns/backslashes; atomic
# `resource_packs.tsv` writes with row/byte caps and IO refusals; the focusable
# Copy/Export pair in the preview ring with D-pad routing and Ctrl+C; bounded
# a11y copy; and no pack or stack mutation.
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

# Godot 4.7 can abort the first headless import in a clean worktree.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_ROOT="${TMPDIR:-/tmp/opencode}"
mkdir -p "$TMP_ROOT"
SMOKE_DIR="$(mktemp -d "$TMP_ROOT/townsmith-resource-packs-export.XXXXXX")"
trap 'rm -rf "$SMOKE_DIR"' EXIT
CONTRACT='^RESOURCE_PACKS_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local label="$1"
	local xdg="$SMOKE_DIR/$label"
	mkdir -p "$xdg"
	set +e
	OUTPUT="$(XDG_DATA_HOME="$xdg" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://resource_packs_export_smoke.tscn 2>&1)"
	STATUS=$?
	set -e
	printf '%s\n' "$OUTPUT"
	if [[ $STATUS -ne 0 ]]; then
		echo "Resource packs export smoke failed ($label): Godot exited with status $STATUS" >&2
		exit 1
	fi
	if grep -Fq '!base.' <<<"$OUTPUT"; then
		echo "Resource packs export smoke failed ($label): missing translation key" >&2
		exit 1
	fi
	LINE="$(grep '^RESOURCE_PACKS_EXPORT status=' <<<"$OUTPUT" | tail -1 || true)"
	if [[ ! "$LINE" =~ $CONTRACT ]]; then
		echo "Resource packs export contract mismatch ($label): ${LINE:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$LINE" >"$SMOKE_DIR/$label.marker"
}

run_once run1
run_once run2
if ! cmp -s "$SMOKE_DIR/run1.marker" "$SMOKE_DIR/run2.marker"; then
	echo "Resource packs export runs differ:" >&2
	diff -u "$SMOKE_DIR/run1.marker" "$SMOKE_DIR/run2.marker" >&2 || true
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Resource packs export smoke failed: locale table is not green" >&2
	exit 1
fi
echo "RESOURCE_PACKS_EXPORT_SMOKE status=ok $(cat "$SMOKE_DIR/run1.marker")"
