#!/usr/bin/env bash
# Advisor history panel Copy / Export TSV contract (docs/57 §5.14, docs/102).
#
# Runs `godot/advisor_history_export_smoke.tscn` headless twice under isolated
# temp XDG_DATA_HOME directories and requires identical markers:
#
#   ADVISOR_HISTORY_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#
# It proves the full history Copy/Export independent of the four-row visible
# slice, scroll, and focus; displayed newest-first order; simulated day/time
# capture and `—` + localized Missing reasons; TSV escaping for
# tabs/newlines/quotes/backslashes; atomic `advisor_history.tsv` writes under an
# injected directory with row/byte cap refusals; the focusable Copy/Export ring
# with Enter/Space/A/click and D-pad activation; EN/DE/pseudo bounded a11y copy;
# and no history entry, panel state, or profile file mutation.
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
CONTRACT='^ADVISOR_HISTORY_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	mkdir -p "$data_dir"
	set +e
	output="$(TOWNSMITH_PROFILE="" XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://advisor_history_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Advisor history export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.' <<<"$output"; then
		echo "Advisor history export smoke failed: missing translation key" >&2
		exit 1
	fi
	marker="$(grep '^ADVISOR_HISTORY_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Advisor history export smoke contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Advisor history export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Advisor history export smoke failed: locale table is not green" >&2
	exit 1
fi
echo "ADVISOR_HISTORY_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
