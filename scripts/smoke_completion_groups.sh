#!/usr/bin/env bash
# Headless contract for construction completion bursts grouped by district
# (docs/100 B-131, docs/101, docs/102).
#
# Builds the debug GDExtension, imports once (with the usual single retry for a
# clean worktree), and runs `godot/completion_groups_smoke.tscn` headless.
# It requires: single completion names building + district; partial mixed
# burst groups as `2 buildings completed in Market District, 1 elsewhere.`;
# all-outside burst stays count-only; deterministic count-desc/name-asc order;
# three named groups cap plus outside + tail within 120 characters; Off /
# Banner preferences; a re-derived baseline and duplicate ids never replay;
# unchanged store checksums and no batch camera anchor; EN/DE plural templates
# and bounded pseudo copy.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

echo "Building debug GDExtension..."
"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 300s "$GODOT_BIN" --headless --path "$ROOT/godot" res://completion_groups_smoke.tscn 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Completion groups smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

LINE="$(grep '^COMPLETION_GROUPS status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Completion groups smoke failed: no COMPLETION_GROUPS marker" >&2
	exit 1
fi
if [[ ! "$LINE" =~ ^COMPLETION_GROUPS\ status=ok\ checks=[0-9]+\ single=1\ group=1\ outside=1\ order=1\ cap=1\ pref=1\ baseline=1\ readonly=1\ i18n=1$ ]]; then
	echo "Completion groups smoke contract mismatch: $LINE" >&2
	exit 1
fi

if ! grep -qx 'COMPLETION_GROUPS_SMOKE status=ok' <<<"$OUTPUT"; then
	echo "Completion groups smoke failed: no COMPLETION_GROUPS_SMOKE status=ok marker" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Completion groups smoke failed: locale table is not green" >&2
	exit 1
fi

echo "Checking pseudo-locale guard..."
PSEUDO_OUTPUT="$("$ROOT/scripts/smoke_pseudo_guard.sh")"
printf '%s\n' "$PSEUDO_OUTPUT"
if ! grep -Fq 'PSEUDO_GUARD status=ok' <<<"$PSEUDO_OUTPUT"; then
	echo "Completion groups smoke failed: pseudo guard is not green" >&2
	exit 1
fi

echo "COMPLETION_GROUPS_SMOKE OK"
