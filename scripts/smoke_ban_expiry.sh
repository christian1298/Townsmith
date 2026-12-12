#!/usr/bin/env bash
# Deterministic smoke for expiring and IP bans (D-041).
#
# Builds the server binary, then exercises the offline operator surface:
#   - an expired identity ban and an expired IP ban are pruned by the next write
#   - an identity ban with --for 30m reports a numeric expiry
#   - an identity ban with --for never reports expires=never
#   - --ban-ip normalizes an IPv4-mapped address and reports a numeric expiry
#   - --ban-list prints both kinds and a stable summary
#
# No listener, no accounts file, no wall-clock comparison except the numeric
# expiry the CLI itself computes.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -n "${TOWNSMITH_SERVER_BIN:-}" ]]; then
	BIN="$TOWNSMITH_SERVER_BIN"
else
	cargo build -q -p townsmith-server --manifest-path "$ROOT/Cargo.toml"
	BIN="$ROOT/target/debug/townsmith-server"
fi
[[ -x "$BIN" ]] || { echo "BAN_EXPIRY status=error error=server-binary-missing" >&2; exit 1; }

DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-ban-expiry.XXXXXX")"
trap 'rm -rf "$DIR"' EXIT
chmod 700 "$DIR"
BANS="$DIR/bans.json"

# Start from a private file that already contains two dead records: one
# identity and one IP. The next write must drop both.
cat >"$BANS" <<'JSON'
{
  "format_version": 1,
  "bans": [
    {
      "account_id": "local:deadbeef",
      "reason": "expired identity",
      "created_at": 1,
      "expires_at": 2
    }
  ],
  "ip_bans": {
    "198.51.100.1": {
      "reason": "expired ip",
      "created_at_unix": 1,
      "expires_at_unix": 2
    }
  }
}
JSON
chmod 600 "$BANS"

run() {
	"$BIN" "$@"
}

# The permanent identity add doubles as the first write after the expired load,
# so the file on disk must no longer contain either dead record.
run --ban-add local:aaaaaaaa --bans "$BANS" --reason "permanent smoke" --for never >/dev/null
run --ban-add local:bbbbbbbb --bans "$BANS" --reason "expiring smoke" --for 30m >/dev/null
run --ban-ip '::ffff:203.0.113.7' --bans "$BANS" --reason "ip smoke" --for 24h >/dev/null

FILE_TEXT="$(cat "$BANS")"
if grep -q 'local:deadbeef\|198\.51\.100\.1' <<<"$FILE_TEXT"; then
	echo "BAN_EXPIRY status=error error=expired-records-survived-write" >&2
	exit 1
fi

LIST="$(run --ban-list "$BANS")"
printf '%s\n' "$LIST"

grep -q '^BAN account=local:aaaaaaaa .*expires=never$' <<<"$LIST" ||
	{ echo "BAN_EXPIRY status=error error=permanent-identity-missing" >&2; exit 1; }
grep -q '^BAN account=local:bbbbbbbb .*expires=[0-9][0-9]*$' <<<"$LIST" ||
	{ echo "BAN_EXPIRY status=error error=expiring-identity-missing" >&2; exit 1; }
grep -q '^BAN_IP ip=203\.0\.113\.7 .*expires=[0-9][0-9]*$' <<<"$LIST" ||
	{ echo "BAN_EXPIRY status=error error=expiring-ip-missing" >&2; exit 1; }
grep -q "^SERVER_BANS status=ok bans=2 ip_bans=1 file=$BANS$" <<<"$LIST" ||
	{ echo "BAN_EXPIRY status=error error=summary-mismatch" >&2; exit 1; }

# Removing the normalized address is a real removal; a second removal is a
# documented no-op.
REMOVED="$(run --ban-remove-ip 203.0.113.7 --bans "$BANS")"
[[ "$REMOVED" == "SERVER_BAN_IP_REMOVE status=ok removed=1 ip_bans=0" ]] ||
	{ echo "BAN_EXPIRY status=error error=remove-ip=$REMOVED" >&2; exit 1; }
AGAIN="$(run --ban-remove-ip 203.0.113.7 --bans "$BANS")"
[[ "$AGAIN" == "SERVER_BAN_IP_REMOVE status=ok removed=0 ip_bans=0" ]] ||
	{ echo "BAN_EXPIRY status=error error=remove-ip-again=$AGAIN" >&2; exit 1; }

echo "BAN_EXPIRY status=ok identity=1 ip=1 expired=1 permanent=1"
