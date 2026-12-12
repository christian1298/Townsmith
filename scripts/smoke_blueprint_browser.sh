#!/usr/bin/env bash
# Headless smoke for the standalone read-only blueprint library browser.
#
# Builds the debug GDExtension when missing, imports once (with the usual
# single retry for a clean worktree), isolates `XDG_DATA_HOME`, and runs
# `godot/blueprint_browser.tscn --library-browser-smoke`. The scene saves two
# small deterministic `.tsbp` packages through the editor bridge, inserts them
# into a temp library, and checks sorted rows, the summary, selection details,
# the empty and error states, and that two refreshes leave the library checksum
# unchanged. The required output is:
#   BLUEPRINT_BROWSER status=ok checks=<N> rows=3 thumbs=1 missing=1 filter=1 keys=1 sort=1 copy=1 deps=1 gallery=1 depsort=1
#   BLUEPRINT_DEPS_INSPECT status=ok present=1 missing=1 order=1 checks=<N>
#   BLUEPRINT_ACTIVATION_PREVIEW status=ok blockers=<N> adds=<N> ready=1 blocked=1 order=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
CONTRACT='^BLUEPRINT_BROWSER\ status=ok\ checks=[0-9]+\ rows=3\ thumbs=1\ missing=1\ filter=1\ keys=1\ sort=1\ copy=1\ deps=1\ gallery=1\ depsort=1$'
INSPECT_CONTRACT='^BLUEPRINT_DEPS_INSPECT\ status=ok\ present=1\ missing=1\ order=1\ checks=[0-9]+$'
PREVIEW_CONTRACT='^BLUEPRINT_ACTIVATION_PREVIEW\ status=ok\ blockers=[0-9]+\ adds=[0-9]+\ ready=1\ blocked=1\ order=1$'

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

# Isolate `user://` so the fixture library cannot touch a real profile.
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"

OUTPUT=""
GODOT_STATUS=0
set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	res://blueprint_browser.tscn -- --library-browser-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT" >&2

if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Blueprint browser smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi

MARKER="$(grep '^BLUEPRINT_BROWSER status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$MARKER" ]]; then
	echo "Blueprint browser smoke failed: no BLUEPRINT_BROWSER status marker" >&2
	exit 1
fi
if [[ ! "$MARKER" =~ $CONTRACT ]]; then
	echo "Blueprint browser smoke contract mismatch: $MARKER" >&2
	exit 1
fi

INSPECT_MARKER="$(grep '^BLUEPRINT_DEPS_INSPECT status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$INSPECT_MARKER" ]]; then
	echo "Blueprint browser smoke failed: no BLUEPRINT_DEPS_INSPECT status marker" >&2
	exit 1
fi
if [[ ! "$INSPECT_MARKER" =~ $INSPECT_CONTRACT ]]; then
	echo "Blueprint dependency inspection contract mismatch: $INSPECT_MARKER" >&2
	exit 1
fi

PREVIEW_MARKER="$(grep '^BLUEPRINT_ACTIVATION_PREVIEW status=' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$PREVIEW_MARKER" ]]; then
	echo "Blueprint browser smoke failed: no BLUEPRINT_ACTIVATION_PREVIEW status marker" >&2
	exit 1
fi
if [[ ! "$PREVIEW_MARKER" =~ $PREVIEW_CONTRACT ]]; then
	echo "Blueprint activation preview contract mismatch: $PREVIEW_MARKER" >&2
	exit 1
fi

echo "BLUEPRINT_BROWSER_SMOKE OK ${MARKER#BLUEPRINT_BROWSER }"
echo "BLUEPRINT_DEPS_INSPECT_SMOKE OK ${INSPECT_MARKER#BLUEPRINT_DEPS_INSPECT }"
echo "BLUEPRINT_ACTIVATION_PREVIEW_SMOKE OK ${PREVIEW_MARKER#BLUEPRINT_ACTIVATION_PREVIEW }"
