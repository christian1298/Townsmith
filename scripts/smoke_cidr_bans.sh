#!/usr/bin/env bash
# Deterministic smoke for CIDR network bans (D-041).
#
# Exercises the offline operator surface and the unit/admission tests that
# back it:
#   - --ban-ip accepts an IPv4 /24 and an IPv6 /32 and --ban-list prints them
#     as BAN_CIDR distinct from exact-host BAN_IP lines
#   - an expired range is pruned by the next write
#   - malformed prefixes (host bits, too-wide mask) exit 2 with
#     ban.cidr_invalid
#   - removing an exact host leaves a covering range, and removing the range
#     leaves an exact host
#   - boundary matching and the served auth_join denial path pass their tests
#
# No listener is started by this script.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -n "${TOWNSMITH_SERVER_BIN:-}" ]]; then
	BIN="$TOWNSMITH_SERVER_BIN"
else
	cargo build -q -p townsmith-server --manifest-path "$ROOT/Cargo.toml"
	BIN="$ROOT/target/debug/townsmith-server"
fi
[[ -x "$BIN" ]] || { echo "CIDR_BANS status=error error=server-binary-missing" >&2; exit 1; }

DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-cidr-bans.XXXXXX")"
trap 'rm -rf "$DIR"' EXIT
chmod 700 "$DIR"
BANS="$DIR/bans.json"

# Start with one dead range. The first add prunes it, so neither the list nor
# the summary may show it afterwards.
cat >"$BANS" <<'JSON'
{
  "format_version": 1,
  "bans": [],
  "ip_bans": {
    "203.0.113.0/24": {
      "reason": "expired range",
      "created_at_unix": 1,
      "expires_at_unix": 2
    }
  }
}
JSON
chmod 600 "$BANS"

fail() {
	echo "CIDR_BANS status=error error=$1" >&2
	exit 1
}

run() {
	"$BIN" "$@"
}

# A v4 range, a v6 range, and an exact host that shares a network with the
# precedence range added below.
run --ban-ip 192.0.2.0/24 --bans "$BANS" --reason "v4 range" --for never >/dev/null
run --ban-ip 2001:db8::/32 --bans "$BANS" --reason "v6 range" --for never >/dev/null
run --ban-ip 198.51.100.0/24 --bans "$BANS" --reason "precedence range" --for never >/dev/null
run --ban-ip 198.51.100.7 --bans "$BANS" --reason "precedence exact" --for never >/dev/null

LIST="$(run --ban-list "$BANS")"
printf '%s\n' "$LIST"

grep -q '^BAN_CIDR cidr=192\.0\.2\.0/24 .*expires=never$' <<<"$LIST" ||
	fail v4-range-missing
grep -q '^BAN_CIDR cidr=2001:db8::/32 .*expires=never$' <<<"$LIST" ||
	fail v6-range-missing
grep -q '^BAN_IP ip=198\.51\.100\.7 .*expires=never$' <<<"$LIST" ||
	fail exact-host-missing
grep -q '203\.0\.113\.0/24' <<<"$LIST" && fail expired-range-survived-write
grep -q "^SERVER_BANS status=ok bans=0 ip_bans=4 file=$BANS$" <<<"$LIST" ||
	fail summary-mismatch

# Removing an exact host must leave the covering range, and removing a range
# must leave an exact host inside it.
REMOVED="$(run --ban-remove-ip 198.51.100.7 --bans "$BANS")"
[[ "$REMOVED" == "SERVER_BAN_IP_REMOVE status=ok removed=1 ip_bans=3" ]] ||
	fail "remove-exact=$REMOVED"
LIST="$(run --ban-list "$BANS")"
grep -q '^BAN_CIDR cidr=198\.51\.100\.0/24 ' <<<"$LIST" ||
	fail range-removed-with-exact

run --ban-ip 198.51.100.7 --bans "$BANS" --reason "precedence exact" --for never >/dev/null
REMOVED="$(run --ban-remove-ip 198.51.100.0/24 --bans "$BANS")"
[[ "$REMOVED" == "SERVER_BAN_IP_REMOVE status=ok removed=1 ip_bans=3" ]] ||
	fail "remove-range=$REMOVED"
LIST="$(run --ban-list "$BANS")"
grep -q '^BAN_IP ip=198\.51\.100\.7 ' <<<"$LIST" ||
	fail exact-removed-with-range
grep -q '198\.51\.100\.0/24' <<<"$LIST" && fail range-survived-remove

# A malformed prefix is a CLI error, not a silent host ban, and the file is
# unchanged by the failed attempt.
for bad in 192.0.2.5/24 192.0.2.0/7 2001:db8::1/32 2001:db8::/15; do
	set +e
	OUT="$(run --ban-ip "$bad" --bans "$BANS" 2>&1)"
	STATUS=$?
	set -e
	[[ $STATUS -eq 2 ]] || fail "malformed-status-$bad=$STATUS"
	grep -q 'code=ban.cidr_invalid' <<<"$OUT" || fail "malformed-code-$bad"
done
run --ban-list "$BANS" >/dev/null || fail list-after-malformed

# Boundary matching, expiry, overlap determinism, and the served admission
# path are Rust tests rather than a second CLI surface.
cargo test -q -p townsmith-server --manifest-path "$ROOT/Cargo.toml" --lib \
	cidr_matches_first_last_and_just_outside_for_both_families >/dev/null 2>&1 ||
	fail boundary-test
cargo test -q -p townsmith-server --manifest-path "$ROOT/Cargo.toml" --lib \
	cidr_range_blocks_auth_join_for_covered_peers_only >/dev/null 2>&1 ||
	fail admission-test
cargo test -q -p townsmith-server --manifest-path "$ROOT/Cargo.toml" --lib \
	overlapping_ranges_are_deterministic_and_order_independent >/dev/null 2>&1 ||
	fail overlap-test
cargo test -q -p townsmith-server --manifest-path "$ROOT/Cargo.toml" --lib \
	cidr_expiry_blocks_until_expired_then_prune_removes_it >/dev/null 2>&1 ||
	fail expired-test

echo "CIDR_BANS status=ok v4=1 v6=1 boundary=1 expired=1 malformed=1 precedence=1"
