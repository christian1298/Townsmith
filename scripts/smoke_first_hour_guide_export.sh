#!/usr/bin/env bash
# Headless first-hour guide Copy / Export TSV contract (docs/94 §6a).
#
# Runs the real guide twice with an isolated XDG_DATA_HOME and compares the
# deterministic markers:
#
#   FIRST_HOUR_GUIDE_EXPORT status=ok checks=<n> copy=1 export=1 order=1 escape=1 refuse=1 focus=1 i18n=1 readonly=1
#   FIRST_HOUR_GUIDE_EXPORT_SMOKE status=ok
#
# Covers full-model deterministic order independent of page/current/collapse/
# focus, the localized ten-column header, `—` plus a localized Missing reason,
# TSV escaping (tabs/newlines/quotes/backslashes), headless clipboard honesty
# plus the injected seam, atomic `first_hour_guide.tsv` export with
# bounds/IO/empty/closed refusals, the Copy/Export focus ring, EN/DE/pseudo
# bounds, and unchanged guide progress.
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
CONTRACT='^FIRST_HOUR_GUIDE_EXPORT status=ok checks=[0-9]+ copy=1 export=1 order=1 escape=1 refuse=1 focus=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" output status marker
	set +e
	output="$(TOWNSMITH_PROFILE="" XDG_DATA_HOME="$XDG_DATA_HOME" timeout 120s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://first_hour_guide_export_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "First-hour guide export smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "First-hour guide export smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'FIRST_HOUR_GUIDE_EXPORT_SMOKE status=ok' <<<"$output"; then
		echo "First-hour guide export smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^FIRST_HOUR_GUIDE_EXPORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "First-hour guide export smoke contract mismatch: $marker" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$XDG_DATA_HOME/first.marker"
run_once "$XDG_DATA_HOME/second.marker"
if ! cmp -s "$XDG_DATA_HOME/first.marker" "$XDG_DATA_HOME/second.marker"; then
	echo "First-hour guide export smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$XDG_DATA_HOME/first.marker")" >&2
	echo "  second: $(cat "$XDG_DATA_HOME/second.marker")" >&2
	exit 1
fi
echo "FIRST_HOUR_GUIDE_EXPORT_SMOKE OK $(cat "$XDG_DATA_HOME/first.marker")"
