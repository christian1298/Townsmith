#!/usr/bin/env bash
# Committed save-compatibility goldens (docs/75 §7.4).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

OUTPUT="$(cargo test -p townsmith-server --test save_golden save_golden_matrix -- --nocapture 2>&1)"
printf '%s\n' "$OUTPUT"

LINE="$(grep "SAVE_GOLDEN " <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Save goldens failed: no marker" >&2
	exit 1
fi
if [[ "$LINE" != *"status=ok"* ]]; then
	echo "Save goldens failed: $LINE" >&2
	exit 1
fi
echo "SAVE_GOLDEN_SMOKE status=ok"
