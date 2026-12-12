#!/usr/bin/env bash
# Deterministic served-ban smoke (D-041).
#
# Builds the server binary and runs `--bans-smoke`, which serves one Admin and
# one Mayor over real loopback TCP with a temporary `0600` ban file:
#   - a non-admin ban_ip is rejected with role.forbidden
#   - an Admin ban_ip normalizes an IPv4-mapped address, persists it, and
#     reports an expiry
#   - the live victim is evicted on its next command
#   - a fresh join from the banned address is refused with auth.banned
#   - list_bans shows the IP record with the same expiry
#   - unban_ip removes it and the original account can join again
#
# On success it prints exactly one line:
#   SERVED_BANS status=ok admin=1 ip=1 evict=1 reject=1 list=1 unban=1 deny=1
# The harness uses no persistent file, no fixed path, and no sleeps.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -n "${TOWNSMITH_SERVER_BIN:-}" ]]; then
	BIN="$TOWNSMITH_SERVER_BIN"
else
	cargo build -q -p townsmith-server --manifest-path "$ROOT/Cargo.toml"
	BIN="$ROOT/target/debug/townsmith-server"
fi
[[ -x "$BIN" ]] || { echo "SERVED_BANS status=error error=server-binary-missing" >&2; exit 1; }

EXPECTED="SERVED_BANS status=ok admin=1 ip=1 evict=1 reject=1 list=1 unban=1 deny=1"
if ! OUTPUT="$("$BIN" --bans-smoke)"; then
	echo "SERVED_BANS status=error error=harness" >&2
	exit 1
fi
if [[ "$OUTPUT" != "$EXPECTED" ]]; then
	echo "SERVED_BANS status=error error=unexpected-output output=$OUTPUT" >&2
	exit 1
fi
printf '%s\n' "$OUTPUT"
