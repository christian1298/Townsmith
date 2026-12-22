#!/usr/bin/env bash
# Headless contract for the in-game controls help overlay's Copy / Export TSV
# (docs/94 §24).
#
# Runs the real overlay twice with an isolated XDG_DATA_HOME and compares the
# deterministic markers:
#
#   CONTROLS_HELP_EXPORT status=ok checks=<n> copy=1 export=1 order=1 escape=1 refuse=1 focus=1 i18n=1 readonly=1
#   CONTROLS_HELP_EXPORT_SMOKE status=ok
#
# Covers full-model deterministic order independent of scroll/focus, the
# localized six-column header, `—` plus a localized Missing reason, TSV
# escaping (tabs/newlines/quotes/backslashes), headless clipboard honesty,
# atomic `controls_help.tsv` export with bounds/IO/empty/unavailable refusals,
# the Tab/pad focus ring, EN/DE/pseudo bounds, and unchanged bindings.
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

XDG_DATA_HOME="$(mktemp -d)"
trap 'rm -rf "$XDG_DATA_HOME"' EXIT
CONTRACT='^CONTROLS_HELP_EXPORT status=ok checks=[0-9]+ copy=1 export=1 order=1 escape=1 refuse=1 focus=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" output status marker
	set +e
	output="$(XDG_DATA_HOME="$XDG_DATA_HOME" timeout 120s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://controls_help_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Controls help export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Controls help export smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'CONTROLS_HELP_EXPORT_SMOKE status=ok' <<<"$output"; then
		echo "Controls help export smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^CONTROLS_HELP_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Controls help export smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$XDG_DATA_HOME/first.marker"
run_once "$XDG_DATA_HOME/second.marker"
if ! cmp -s "$XDG_DATA_HOME/first.marker" "$XDG_DATA_HOME/second.marker"; then
	echo "Controls help export smoke failed: markers differ between runs" >&2
	exit 1
fi
echo "CONTROLS_HELP_EXPORT_SMOKE OK $(cat "$XDG_DATA_HOME/first.marker")"
