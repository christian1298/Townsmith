#!/usr/bin/env bash
# Deterministic D-040 Admin rollback smoke.
#
# Runs `townsmith-server --rollback-smoke`: one ephemeral loopback listener with
# a journal and a one-entry boundary ring, driven through hello, three accepted
# roads, a read-only preview, a wrong-checksum rejection, a matching apply,
# resync, restore, and the Admin audit entry. No sleeps and no wall clock.
#
# The success marker must appear exactly once and no error marker may appear.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MARKER='^SERVER_ROLLBACK preview=1 checksum=1 wrong_checksum=1 apply=1 restore=1 audit=1 epoch=1 status=ok$'

output="$(
	cd "$ROOT"
	TMPDIR="${TMPDIR:-/tmp}" cargo run -q --release -p townsmith-server -- --rollback-smoke 2>&1
)"
printf '%s\n' "$output" >&2

if grep -q '^SERVER_ROLLBACK status=error' <<<"$output"; then
	echo "Rollback smoke failed: server reported an error marker" >&2
	exit 1
fi

count="$(grep -cE "$MARKER" <<<"$output" || true)"
if [[ "$count" -ne 1 ]]; then
	echo "Rollback smoke failed: expected exactly one success marker, found $count" >&2
	exit 1
fi

echo "ROLLBACK_SMOKE status=ok preview=1 apply=1 restore=1 audit=1 epoch=1"
