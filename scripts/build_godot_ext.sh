#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${1:-debug}"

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
DEST="$ROOT/godot/bin/libtownsmith_core.so"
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
