#!/usr/bin/env bash
# Launch the default Townsmith game for manual testing.
#
# Usage:
#   ./run.sh                  # main menu, debug extension
#   ./run.sh release          # main menu, release extension
#   ./run.sh world            # straight into the city/world scene (fresh sandbox)
#   ./run.sh editor           # straight into the blueprint editor
#   ./run.sh -- --playtest    # extra args after `--` go to the game
#
# Environment:
#   GODOT=/path/to/godot      # Godot 4.7+ binary (default: godot on PATH)
#
# The script rebuilds the GDExtension when the library is missing or older than
# the Rust sources, imports the project into a fresh checkout, then runs the
# game. Saves live in Godot's user data directory, not in the checkout, so they
# carry across worktrees and rebuilds.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GODOT_BIN="${GODOT:-godot}"
LIB="$ROOT/godot/bin/libtownsmith_core.so"

MODE="debug"
SCENE=""
GODOT_ARGS=()
USER_ARGS=()

usage() {
	sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

# First positional argument selects build mode or a starting scene.
if [[ $# -gt 0 ]]; then
	case "$1" in
		-h|--help|help)
			usage
			exit 0
			;;
		debug|release)
			MODE="$1"
			shift
			;;
		world)
			SCENE="res://world_placement.tscn"
			shift
			;;
		editor)
			SCENE="res://editor.tscn"
			shift
			;;
		menu|main|main-menu)
			shift
			;;
	esac
fi

# Everything before `--` goes to Godot (flags, values, scene paths); everything
# after it is forwarded to the game as user args, e.g. `-- --playtest`.
while [[ $# -gt 0 ]]; do
	if [[ "$1" == "--" ]]; then
		shift
		USER_ARGS=("$@")
		break
	fi
	GODOT_ARGS+=("$1")
	shift
done

if ! command -v "$GODOT_BIN" >/dev/null 2>&1 && [[ ! -x "$GODOT_BIN" ]]; then
	echo "Godot not found: '$GODOT_BIN'." >&2
	echo "Install Godot 4.7+ or set GODOT=/path/to/godot." >&2
	exit 1
fi

if [[ ! -f "$LIB" ]] || [[ -n "$(find "$ROOT/crates" "$ROOT/Cargo.toml" -newer "$LIB" \( -name '*.rs' -o -name 'Cargo.toml' \) -print -quit 2>/dev/null)" ]]; then
	echo "Building the $MODE GDExtension..."
	if ! "$ROOT/scripts/build_godot_ext.sh" "$MODE"; then
		echo "GDExtension build failed." >&2
		echo "If the error mentions E0463/missing crates, SIGBUS, or a failed shared-object map," >&2
		echo "the Cargo target cache may be corrupted. Recover with:" >&2
		echo "  cargo clean --manifest-path \"$ROOT/Cargo.toml\"   # or remove ${CARGO_TARGET_DIR:-$ROOT/target}" >&2
		echo "then rerun ./run.sh, or retry with a fresh CARGO_TARGET_DIR. See docs/103." >&2
		exit 1
	fi
fi

# A fresh worktree has no .godot cache; import once so scenes and resources load.
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	echo "Importing the Godot project..."
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

if [[ -z "$SCENE" ]]; then
	echo "Launching Townsmith (main menu, $MODE)."
else
	echo "Launching Townsmith ($SCENE, $MODE)."
fi

CMD=("$GODOT_BIN" --path "$ROOT/godot")
if [[ ${#GODOT_ARGS[@]} -gt 0 ]]; then
	CMD+=("${GODOT_ARGS[@]}")
fi
if [[ -n "$SCENE" ]]; then
	CMD+=("$SCENE")
fi
if [[ ${#USER_ARGS[@]} -gt 0 ]]; then
	CMD+=(-- "${USER_ARGS[@]}")
fi

exec "${CMD[@]}"
