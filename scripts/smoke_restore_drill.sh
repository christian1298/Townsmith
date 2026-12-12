#!/usr/bin/env bash
# Smoke the deterministic restore drill (docs/106 - Rollback Runbook.md).
#
#   ./scripts/smoke_restore_drill.sh
#
# Runs the stub self-test (four cases) and a real five-save rotation chain
# against the server binary, asserts the marker shapes, and confirms the drill
# removed its workspace. No network, no display, no fixed sleeps.
# Output ends with RESTORE_DRILL_SMOKE status=ok.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DRILL="$ROOT/scripts/restore_drill.sh"

if [[ ! -x "$DRILL" ]]; then
	echo "smoke_restore_drill: missing or not executable: $DRILL" >&2
	exit 2
fi

BASE="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-restore-drill-smoke.XXXXXX")"
trap 'rm -rf "$BASE"' EXIT
WORK="$BASE/work"
mkdir -p "$WORK"

SELFTEST_OUT="$BASE/selftest.out"
SELFTEST_ERR="$BASE/selftest.err"
MAIN_OUT="$BASE/main.out"
MAIN_ERR="$BASE/main.err"

if ! "$DRILL" --self-test >"$SELFTEST_OUT" 2>"$SELFTEST_ERR"; then
	cat "$SELFTEST_OUT" "$SELFTEST_ERR" >&2
	echo "smoke_restore_drill: self-test failed" >&2
	exit 2
fi
grep -qx 'RESTORE_DRILL_SELFTEST status=ok cases=4' "$SELFTEST_OUT" || {
	cat "$SELFTEST_OUT" "$SELFTEST_ERR" >&2
	echo "smoke_restore_drill: self-test marker mismatch" >&2
	exit 2
}

if ! "$DRILL" "$WORK" >"$MAIN_OUT" 2>"$MAIN_ERR"; then
	cat "$MAIN_OUT" "$MAIN_ERR" >&2
	echo "smoke_restore_drill: main drill failed" >&2
	exit 2
fi

MARKER="$(grep '^RESTORE_DRILL status=ok ' "$MAIN_OUT" | tail -n 1 || true)"
if [[ ! "$MARKER" =~ ^RESTORE_DRILL\ status=ok\ steps=[0-9]+\ backups=4\ corrupt=1\ restore=1\ verify=1\ checksum=[0-9a-f]+$ ]]; then
	cat "$MAIN_OUT" "$MAIN_ERR" >&2
	echo "smoke_restore_drill: marker mismatch: $MARKER" >&2
	exit 2
fi
if [[ "$(grep -c '^RESTORE_DRILL status=ok ' "$MAIN_OUT")" -ne 1 ]]; then
	cat "$MAIN_OUT" >&2
	echo "smoke_restore_drill: expected exactly one final marker" >&2
	exit 2
fi
if [[ "$(grep -c '^RESTORE_DRILL_CMD ' "$MAIN_ERR")" -lt 1 ]]; then
	echo "smoke_restore_drill: drill printed no replayable commands" >&2
	exit 2
fi
if find "$WORK" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
	cat "$MAIN_OUT" "$MAIN_ERR" >&2
	echo "smoke_restore_drill: drill left its workspace behind" >&2
	exit 2
fi

echo "SELFTEST: $(cat "$SELFTEST_OUT")"
echo "MARKER:   $MARKER"
echo "RESTORE_DRILL_SMOKE status=ok"
