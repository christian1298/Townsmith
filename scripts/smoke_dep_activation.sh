#!/usr/bin/env bash
# Deterministic dependency-activation smoke (blueprint packages).
#
# Seeds a temporary content-addressed library with a dependency, a package that
# declares it, and a two-package cycle, then drives the authoritative placement
# path: dependency-first activation, cycle refusal without funds or registry
# mutation, save/load persistence, a byte-identical base-only save, and a
# missing-on-load failure closed as `activate.missing`.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

set +e
OUTPUT="$(timeout 180s cargo run --quiet --manifest-path "$ROOT/Cargo.toml" \
	-p townsmith-server -- --dep-activation-smoke 2>&1)"
STATUS=$?
set -e
printf '%s\n' "$OUTPUT"

if [[ $STATUS -ne 0 ]]; then
	echo "Dependency activation smoke failed: server exited with status $STATUS" >&2
	exit 1
fi

LINE="$(grep '^DEP_ACTIVATION ' <<<"$OUTPUT" | tail -1 || true)"
if [[ -z "$LINE" ]]; then
	echo "Dependency activation smoke failed: no DEP_ACTIVATION marker" >&2
	exit 1
fi
EXPECTED='DEP_ACTIVATION status=ok order=1 cycle=1 atomic=1 persist=1 base=1 missing=1'
if [[ "$LINE" != "$EXPECTED" && "$LINE" != "$EXPECTED "* ]]; then
	echo "Dependency activation smoke contract mismatch: $LINE" >&2
	exit 1
fi
