#!/usr/bin/env bash
# Crash-report consent smoke (docs/107).
#
# Runs the headless GDScript contract, then proves the real wrapper honours
# `off` through `scripts/privacy_consent.sh` (the same predicate it sources):
# no log directory, no report, and the required marker. It also captures an
# `ask` run through `--settings` so both settings paths stay exercised.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
EXPECTED='PRIVACY_CONSENT status=ok default=ask off=1 ask=1 always=1 persist=1 capture=1'

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

set +e
OUTPUT="$(timeout 60s "$GODOT_BIN" --headless --path "$ROOT/godot" \
	--script res://privacy_consent_smoke.gd 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT" >&2
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Privacy consent smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^PRIVACY_CONSENT ' <<<"$OUTPUT" | tail -1 || true)"
if [[ "$LINE" != "$EXPECTED" ]]; then
	echo "Privacy consent contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-privacy-consent.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# `off` through TOWNSMITH_SETTINGS: the child runs, nothing is written.
printf '[settings]\nversion=1\n\n[privacy]\ncrash_reports="off"\n' > "$TMP/off.cfg"
set +e
OFF_OUT="$(CRASH_REPORT_TEST_CHILD='printf "privacy-off-child\n"; exit 9' \
	TOWNSMITH_SETTINGS="$TMP/off.cfg" "$ROOT/scripts/crash_report.sh" \
	--out "$TMP/out" 2>&1)"
OFF_STATUS=$?
set -e
printf '%s\n' "$OFF_OUT" >&2
if [[ $OFF_STATUS -ne 9 ]]; then
	echo "Off consent changed the child exit: $OFF_STATUS" >&2
	exit 1
fi
if ! grep -qx 'CRASH_CONSENT skipped=1 reason=off' <<<"$OFF_OUT"; then
	echo "Off consent did not print CRASH_CONSENT skipped=1 reason=off" >&2
	exit 1
fi
if [[ -e "$TMP/out" ]]; then
	echo "Off consent wrote output under $TMP/out" >&2
	exit 1
fi

# `ask` through --settings: capture stays local and produces the report.
printf '[settings]\nversion=1\n\n[privacy]\ncrash_reports="ask"\n' > "$TMP/ask.cfg"
set +e
ASK_OUT="$(CRASH_REPORT_TEST_CHILD='printf "privacy-ask-child\n"; exit 5' \
	"$ROOT/scripts/crash_report.sh" --settings "$TMP/ask.cfg" \
	--out "$TMP/out" 2>&1)"
ASK_STATUS=$?
set -e
printf '%s\n' "$ASK_OUT" >&2
if [[ $ASK_STATUS -ne 5 ]]; then
	echo "Ask consent changed the child exit: $ASK_STATUS" >&2
	exit 1
fi
if ! grep -q '^CRASH_REPORT status=captured ' <<<"$ASK_OUT"; then
	echo "Ask consent did not capture a local report" >&2
	exit 1
fi
if ! grep -q '^crash_reports=ask$' "$TMP"/out/crash_*/environment.txt; then
	echo "Captured environment did not record crash_reports=ask" >&2
	exit 1
fi

printf '%s\n' "$EXPECTED"
