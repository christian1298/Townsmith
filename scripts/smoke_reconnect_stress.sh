#!/usr/bin/env bash
# Four-client reconnect stress (D-041; docs/104).
#
# Runs the deterministic listener-boundary test three times. The test itself
# injects the auth clock and advances ticks with commands, so there are no
# wall-clock sleeps; the repetitions catch ordering leaks, not timing.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
ROUNDS="${RECONNECT_ROUNDS:-3}"
for round in $(seq 1 "$ROUNDS"); do
	if ! cargo test -q -p townsmith-server --test four_client_reconnect -- --nocapture >"${TMPDIR:-/tmp}/reconnect-stress-$round.log" 2>&1; then
		echo "RECONNECT_STRESS status=error run=$round"
		tail -20 "${TMPDIR:-/tmp}/reconnect-stress-$round.log" >&2
		exit 1
	fi
	if ! grep -q "test result: ok" "${TMPDIR:-/tmp}/reconnect-stress-$round.log"; then
		echo "RECONNECT_STRESS status=error run=$round reason=no-ok"
		exit 1
	fi
done
echo "RECONNECT_STRESS clients=4 rounds=$ROUNDS status=ok"
