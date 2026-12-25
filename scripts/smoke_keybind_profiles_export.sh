#!/usr/bin/env bash
# Headless contract for the keybind profiles Copy / Export TSV actions
# (docs/102, docs/86).
#
# Runs `godot/keybind_profiles_export_smoke.tscn` twice headless under
# isolated temp XDG_DATA_HOME dirs with `--profile keybind_profiles_export_smoke`
# and requires identical markers:
#   KEYBIND_PROFILES_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
#
# Covers the whole modeled catalog table in ascending action-id order,
# localized headers/labels/values, `—` + Missing reasons, tab/CR/LF/quote/
# backslash escaping, deterministic output independent of dictionary order,
# search/scroll/focus/import-picker selection, injectable clipboard copy with
# an honest headless fallback, atomic `user://exports/keybind_profiles.tsv`
# export with injectable directory/bounds and IO refusal, pair focus/pad
# routing, EN/DE plus pseudo bounds, and read-only behavior.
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
CONTRACT='^KEYBIND_PROFILES_EXPORT status=ok checks=[0-9]+ copy=1 export=1 full=1 order=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	mkdir -p "$data_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 240s \
		"$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
		res://keybind_profiles_export_smoke.tscn -- \
		--profile keybind_profiles_export_smoke 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Keybind profiles export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Keybind profiles export smoke failed: missing translation key" >&2
		exit 1
	fi
	if grep -q '^KEYBIND_PROFILES_EXPORT_FAIL ' <<<"$output"; then
		echo "Keybind profiles export smoke failed: a check reported a failure" >&2
		exit 1
	fi
	marker="$(grep '^KEYBIND_PROFILES_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Keybind profiles export contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Keybind profiles export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi
echo "KEYBIND_PROFILES_EXPORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
