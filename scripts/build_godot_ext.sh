#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${1:-debug}"
DEST="$ROOT/godot/bin/libtownsmith_core.so"

# CI builds the debug extension once per job and sets TOWNSMITH_REUSE_EXT=1;
# smoke scripts call this helper repeatedly, so skip the cargo metadata/build
# round-trip while the copied library is still newer than every Rust source and
# Cargo manifest. Local builds (env unset) and release requested after a debug
# artifact keep their existing unconditional behavior.
if [[ "${TOWNSMITH_REUSE_EXT:-0}" == "1" && "$MODE" == "debug" && -f "$DEST" ]]; then
	if [[ -z "$(find "$ROOT/crates" "$ROOT/Cargo.toml" "$ROOT/Cargo.lock" -newer "$DEST" -print -quit 2>/dev/null)" ]]; then
		exit 0
	fi
fi

if ! METADATA="$(cargo metadata --manifest-path "$ROOT/Cargo.toml" --no-deps --format-version 1)"; then
	echo "Failed to resolve the Cargo target directory." >&2
	exit 1
fi
TARGET_DIR="$(python3 -c 'import json, sys; print(json.load(sys.stdin)["target_directory"])' <<<"$METADATA")"

if [[ "$MODE" == "release" ]]; then
	cargo build --manifest-path "$ROOT/Cargo.toml" --release -p godot_ext
	SOURCE="$TARGET_DIR/release/libtownsmith_core.so"
else
	cargo build --manifest-path "$ROOT/Cargo.toml" -p godot_ext
	SOURCE="$TARGET_DIR/debug/libtownsmith_core.so"
fi

if [[ ! -f "$SOURCE" ]]; then
	echo "Built GDExtension library not found: $SOURCE" >&2
	exit 1
fi

mkdir -p "$ROOT/godot/bin"
TMP=""
cleanup() {
	if [[ -n "$TMP" ]]; then
		rm -f "$TMP"
	fi
}
trap cleanup EXIT
TMP="$(mktemp "$ROOT/godot/bin/.libtownsmith_core.so.XXXXXX")"
cp "$SOURCE" "$TMP"
chmod --reference="$SOURCE" "$TMP"
mv -f "$TMP" "$DEST"
TMP=""
echo "Copied $SOURCE -> $DEST"
if [[ -x "$ROOT/scripts/version.sh" ]]; then
	read -r BUILD_VERSION BUILD_COMMIT BUILD_DIRTY <<<"$(./scripts/version.sh | sed -n 's/version=\([^ ]*\) commit=\([^ ]*\) dirty=\([^ ]*\)/\1 \2 \3/p')"
	echo "BUILD_INFO version=${BUILD_VERSION:-unknown} commit=${BUILD_COMMIT:-unknown} dirty=${BUILD_DIRTY:-0}"
fi
