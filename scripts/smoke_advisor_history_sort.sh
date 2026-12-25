#!/usr/bin/env bash
# Deterministic advisor history Sort contract (Default, Newest, Oldest,
# Severity, Advisor, Name) shared by the history rows and Copy/Export
# (docs/57 §5.14, docs/102).
#
# Runs `godot/advisor_history_sort_smoke.tscn` headless twice under isolated
# temp XDG_DATA_HOME directories and requires identical markers:
#
#   ADVISOR_HISTORY_SORT status=ok checks=<n> default=1 newest=1 oldest=1 severity=1 advisor=1 name=1 tie=1 display=1 export=1 focus=1 pad=1 i18n=1 readonly=1
#
# It proves Default keeps the stored newest-first order and byte-identical
# export, Newest/Oldest order by simulated day/time with unstamped entries last,
# Severity is attention-first, Advisor sorts by code, Name by localized title,
# every mode ends on deterministic sequence/recency tie-breakers, the four-row
# visible slice and Copy/Export share the active order, the focusable Sort row
# joins the existing history ring with D-pad/keyboard activation, EN/DE labels
# differ with bounded pseudo a11y, and sorting never mutates entries, panel
# state, or the profile history file.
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
# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
CONTRACT='^ADVISOR_HISTORY_SORT status=ok checks=[0-9]+ default=1 newest=1 oldest=1 severity=1 advisor=1 name=1 tie=1 display=1 export=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	mkdir -p "$data_dir"
	set +e
	output="$(TOWNSMITH_PROFILE="" XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://advisor_history_sort_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Advisor history sort smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.' <<<"$output"; then
		echo "Advisor history sort smoke failed: missing translation key" >&2
		exit 1
	fi
	marker="$(grep '^ADVISOR_HISTORY_SORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Advisor history sort smoke contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Advisor history sort smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Advisor history sort smoke failed: locale table is not green" >&2
	exit 1
fi
echo "ADVISOR_HISTORY_SORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
