#!/usr/bin/env bash
# Deterministic F1 Loans & debt sort contract (Default, Remaining principal,
# Interest/day, Payoff day, Original amount) layered on the read-only section.
#
# Builds/uses the debug GDExtension, imports once with the clean-worktree retry,
# and runs `godot/loans_sort_smoke.tscn` headless twice under isolated temp
# XDG_DATA_HOME dirs. Requires:
#   LOANS_SORT status=ok checks=<n> principal=1 interest=1 payoff=1 amount=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1
#   LOANS_SORT_SMOKE status=ok
#
# Covers exact Default row order/Copy/Export bytes, numeric ascending modes with
# loan-index and payload tie-breakers, sort before the eight-row display cap,
# shared a11y/Copy/Export order, focus/pad/keyboard/RTL/pointer cycling,
# session reset on reveal, empty/unavailable refusals, EN/DE/pseudo bounds,
# photo-mode hiding, and unchanged treasury/save checksums.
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
CONTRACT='^LOANS_SORT status=ok checks=[0-9]+ principal=1 interest=1 payoff=1 amount=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	mkdir -p "$data_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://loans_sort_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Loans sort smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Loans sort smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'LOANS_SORT_SMOKE status=ok' <<<"$output"; then
		echo "Loans sort smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^LOANS_SORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Loans sort smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Loans sort smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Loans sort smoke failed: locale table is not green" >&2
	exit 1
fi
echo "LOANS_SORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
