#!/usr/bin/env bash
# Chunk-local vs full editor remesh benchmark (docs/15).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMPDIR="${TMPDIR:-/media/Y/tmp}"
export TMPDIR
exec cargo run --release --manifest-path "$ROOT/Cargo.toml" -p townsmith-bench \
	--bin editor_remesh -- "$@"
