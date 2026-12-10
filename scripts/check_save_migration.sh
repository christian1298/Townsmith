#!/usr/bin/env bash
# Older-shape save migration fixture (docs/75 §7.5).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
OUTPUT="$(cargo test -p townsmith-server --test save_migration save_migration_older_shape_defaults_the_stripped_store -- --nocapture 2>&1)"
printf '%s\n' "$OUTPUT"
LINE="$(grep "SAVE_MIGRATION " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" || "$LINE" != *"status=ok"* ]]; then
	echo "Save migration failed: ${LINE:-no marker}" >&2
	exit 1
fi
echo "SAVE_MIGRATION_SMOKE status=ok"
