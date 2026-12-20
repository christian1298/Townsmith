#!/usr/bin/env bash
# Per-profile recently used material persistence smoke (docs/98 §13b).
#
# Runs two processes under an isolated XDG_DATA_HOME and the dedicated
# `editor_recent_persist_smoke` profile: `--phase seed` selects materials and
# writes the profile file, then `--phase verify` starts a fresh editor to prove
# startup restore plus MRU/isolation/fallback/clear/pad/i18n contracts.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the very first headless import while creating the
# project cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT
export XDG_DATA_HOME="$SMOKE_DIR/xdg"
mkdir -p "$XDG_DATA_HOME"
PROFILE="editor_recent_persist_smoke"

run_phase() {
	local phase="$1"
	local output status
	set +e
	output="$(timeout 90s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://editor.tscn -- --recent-persist-smoke --phase "$phase" \
		--profile "$PROFILE" 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output"
	if [[ $status -ne 0 ]]; then
		echo "Recent materials persistence smoke failed: phase=$phase Godot exited with status $status" >&2
		exit 1
	fi
	if [[ "$phase" == "seed" ]]; then
		if ! grep -Fxq "EDITOR_RECENT_PERSIST_SEED status=ok" <<<"$output"; then
			echo "Recent materials persistence seed failed: no seed marker" >&2
			exit 1
		fi
		return
	fi
	local line
	line="$(grep "EDITOR_RECENT_PERSIST " <<<"$output" | tail -1 || true)"
	if [[ -z "$line" ]]; then
		echo "Recent materials persistence smoke failed: no marker" >&2
		exit 1
	fi
	if [[ ! "$line" =~ ^EDITOR_RECENT_PERSIST\ status=ok\ checks=[0-9]+\ persist=1\ reload=1\ isolate=1\ cap=1\ corrupt=1\ clear=1\ pad=1\ i18n=1\ clearui=1$ ]]; then
		echo "Recent materials persistence smoke contract mismatch: $line" >&2
		exit 1
	fi
}

run_phase seed
run_phase verify
echo "EDITOR_RECENT_PERSIST_SMOKE OK"
