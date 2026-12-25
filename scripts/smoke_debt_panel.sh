#!/usr/bin/env bash
# Headless Loans & debt panel and early-repayment contract
# (docs/53, docs/57 §5.14, docs/101, docs/100 B-100).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, runs the real world-scene fixture twice headless, requires the same
# marker both times, and checks the EN/DE locale table.
#
# Success:
#   DEBT_PANEL status=ok checks=<n> rows=1 repay=1 partial=1 payoff=1 confirm=1 cancel=1 funds=1 empty=1 readonly=1 pad=1 i18n=1
#   LOAN_PARTIAL status=ok checks=<n> partial=1 default=1 refuse=1 persist=1 pad=1 i18n=1
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null

if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^DEBT_PANEL status=ok checks=[0-9]+ rows=1 repay=1 partial=1 payoff=1 confirm=1 cancel=1 funds=1 empty=1 readonly=1 pad=1 i18n=1$'
PARTIAL_CONTRACT='^LOAN_PARTIAL status=ok checks=[0-9]+ partial=1 default=1 refuse=1 persist=1 pad=1 i18n=1$'

run_panel() {
	local log="$1"
	local output
	local godot_status
	set +e
	output="$(timeout 180s "$GODOT_BIN" --headless --path "$ROOT/godot" res://debt_panel_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Debt panel smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Debt panel smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^DEBT_PANEL status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Debt panel smoke failed: no DEBT_PANEL status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Debt panel smoke contract mismatch: $marker" >&2
		exit 1
	fi
	local partial_marker
	partial_marker="$(grep '^LOAN_PARTIAL status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$partial_marker" ]]; then
		echo "Debt panel smoke failed: no LOAN_PARTIAL status marker" >&2
		exit 1
	fi
	if [[ ! "$partial_marker" =~ $PARTIAL_CONTRACT ]]; then
		echo "Loan partial smoke contract mismatch: $partial_marker" >&2
		exit 1
	fi

	printf '%s\n%s\n' "$marker" "$partial_marker" >"$log"
}

run_panel "$SMOKE_DIR/first.marker"
run_panel "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Debt panel smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Debt panel smoke failed: locale table is not green" >&2
	exit 1
fi

FIRST_DEBT="$(sed -n '1p' <<<"$FIRST_MARKER")"
FIRST_PARTIAL="$(sed -n '2p' <<<"$FIRST_MARKER")"
echo "DEBT_PANEL_SMOKE OK ${FIRST_DEBT#DEBT_PANEL }"
echo "LOAN_PARTIAL_SMOKE OK ${FIRST_PARTIAL#LOAN_PARTIAL }"
