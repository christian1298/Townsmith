#!/usr/bin/env bash
# Headless custom loan borrowing contract for the F1 Loans & debt section
# (docs/53 §5, docs/57 §5.14, docs/101, docs/100 B-116/B-149).
#
# Builds the debug GDExtension, imports once with the usual clean-worktree
# retry, runs the real world-scene fixture twice headless, requires the same
# marker both times, and checks the EN/DE locale table.
#
# Success:
#   LOAN_BORROW status=ok checks=<n> borrow=1 amount=1 quote=1 cancel=1 confirm=1 refuse=1 focus=1 pad=1 i18n=1 readonly=1
#   LOAN_BORROW_SMOKE status=ok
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

CONTRACT='^LOAN_BORROW status=ok checks=[0-9]+ borrow=1 amount=1 quote=1 cancel=1 confirm=1 refuse=1 focus=1 pad=1 i18n=1 readonly=1$'
SMOKE_CONTRACT='^LOAN_BORROW_SMOKE status=ok$'

run_panel() {
	local log="$1"
	local data_dir="$2"
	local output
	local godot_status
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://loan_borrow_smoke.tscn 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Loan borrow smoke failed: Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Loan borrow smoke failed: missing translation key" >&2
		exit 1
	fi

	local marker
	marker="$(grep '^LOAN_BORROW status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" ]]; then
		echo "Loan borrow smoke failed: no LOAN_BORROW status marker" >&2
		exit 1
	fi
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Loan borrow smoke contract mismatch: $marker" >&2
		exit 1
	fi
	local smoke_marker
	smoke_marker="$(grep '^LOAN_BORROW_SMOKE status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$smoke_marker" ]]; then
		echo "Loan borrow smoke failed: no LOAN_BORROW_SMOKE status marker" >&2
		exit 1
	fi
	if [[ ! "$smoke_marker" =~ $SMOKE_CONTRACT ]]; then
		echo "Loan borrow smoke contract mismatch: $smoke_marker" >&2
		exit 1
	fi

	printf '%s\n%s\n' "$marker" "$smoke_marker" >"$log"
}

mkdir -p "$SMOKE_DIR/data_first" "$SMOKE_DIR/data_second"
run_panel "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_panel "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"
if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Loan borrow smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Loan borrow smoke failed: locale table is not green" >&2
	exit 1
fi

FIRST_BORROW="$(sed -n '1p' <<<"$FIRST_MARKER")"
echo "LOAN_BORROW_SMOKE OK ${FIRST_BORROW#LOAN_BORROW }"
