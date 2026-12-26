#!/usr/bin/env bash
# Deterministic smoke for the authoritative batch building move command.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER="${TOWNSMITH_SERVER:-$ROOT/target/debug/townsmith-server}"

if [[ ! -x "$SERVER" ]]; then
	cargo build -q -p townsmith-server --manifest-path "$ROOT/Cargo.toml"
	SERVER="$ROOT/target/debug/townsmith-server"
fi

FIRST="$("$SERVER" --batch-move-smoke)"
SECOND="$("$SERVER" --batch-move-smoke)"

if [[ "$FIRST" != "$SECOND" ]]; then
	echo "SERVER_BATCH_MOVE not deterministic: first=$FIRST second=$SECOND" >&2
	exit 1
fi
if [[ ! "$FIRST" =~ ^SERVER_BATCH_MOVE\ status=ok\ placed=1\ mixed=1\ rollback=1\ duplicate=1\ limit=1\ empty=1\ incomplete=1\ lock=1\ policy=1\ readonly=1\ unauthorized=1\ idempotent=1\ save=1\ reload=1\ checksum=[0-9a-f]{16}$ ]]; then
	echo "unexpected SERVER_BATCH_MOVE marker: $FIRST" >&2
	exit 1
fi

echo "$FIRST"
