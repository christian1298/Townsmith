#!/usr/bin/env bash
# Deterministic smoke for the authoritative workshop-recipe mutation command.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER="${TOWNSMITH_SERVER:-$ROOT/target/debug/townsmith-server}"

if [[ ! -x "$SERVER" ]]; then
	cargo build -q -p townsmith-server --manifest-path "$ROOT/Cargo.toml"
	SERVER="$ROOT/target/debug/townsmith-server"
fi

FIRST="$("$SERVER" --recipe-smoke)"
SECOND="$("$SERVER" --recipe-smoke)"

if [[ "$FIRST" != "$SECOND" ]]; then
	echo "SERVER_RECIPE not deterministic: first=$FIRST second=$SECOND" >&2
	exit 1
fi
if [[ ! "$FIRST" =~ ^SERVER_RECIPE\ status=ok\ placed=1\ updated=1\ idempotent=1\ refused=1\ paused=1\ unauthorized=1\ readonly=1\ save=1\ reload=1\ checksum=[0-9a-f]{16}$ ]]; then
	echo "unexpected SERVER_RECIPE marker: $FIRST" >&2
	exit 1
fi

echo "$FIRST"
