#!/usr/bin/env bash
# Deterministic smoke for the authoritative building move command (docs/101 B-134).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER="${TOWNSMITH_SERVER:-$ROOT/target/debug/townsmith-server}"

if [[ ! -x "$SERVER" ]]; then
	cargo build -q -p townsmith-server --manifest-path "$ROOT/Cargo.toml"
	SERVER="$ROOT/target/debug/townsmith-server"
fi

FIRST="$("$SERVER" --move-smoke)"
SECOND="$("$SERVER" --move-smoke)"

if [[ "$FIRST" != "$SECOND" ]]; then
	echo "SERVER_MOVE not deterministic: first=$FIRST second=$SECOND" >&2
	exit 1
fi
if [[ ! "$FIRST" =~ ^SERVER_MOVE\ status=ok\ placed=1\ incomplete=1\ moved=1\ overlap=1\ policy=1\ funds=1\ unauthorized=1\ save=1\ reload=1\ checksum=[0-9a-f]{16}$ ]]; then
	echo "unexpected SERVER_MOVE marker: $FIRST" >&2
	exit 1
fi

echo "$FIRST"
