#!/usr/bin/env bash
# Aggregated headless gate for the M0 first-settlement vertical slice
# (docs/94). Runs the canonical M0 smoke list from scripts/m0_smoke_list.sh
# in sequence, writes each smoke's output to its own log under an optional
# caller-supplied directory, and prints a single summary line on stdout:
#
#   M0_SMOKE status=ok smokes=17 log=<dir>
#
# Any failing step stops the run and prints
#
#   M0_SMOKE status=error step=<name>
#
# Usage:
#   ./scripts/smoke_m0.sh [log-dir]
#
# `log-dir` defaults to a fresh `mktemp -d`. GODOT and TMPDIR follow the same
# conventions as the individual smokes: set GODOT to the Godot binary and
# TMPDIR to the scratch directory of your choice.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
LOG_DIR="${1:-${M0_SMOKE_DIR:-$(mktemp -d)}}"
mkdir -p "$LOG_DIR"
LOG_DIR="$(cd "$LOG_DIR" && pwd)"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	echo "M0_SMOKE status=error step=godot"
	exit 2
fi

run_smoke() {
	local name="$1"
	local log="$LOG_DIR/$name.log"

	echo "== $name ==" >&2
	# Keep smoke stdout out of the summary channel; it lands in the log.
	if ! GODOT="$GODOT_BIN" bash "$ROOT/scripts/smoke_$name.sh" >"$log" 2>&1; then
		echo "M0 smoke '$name' failed; see $log" >&2
		tail -n 40 "$log" >&2 || true
		echo "M0_SMOKE status=error step=$name"
		exit 1
	fi
	echo "$name ok ($log)" >&2
}

# The canonical order lives in scripts/m0_smoke_list.sh; this aggregate owns
# only execution, logging, and fail-fast behaviour.
if ! list_names="$(bash "$ROOT/scripts/m0_smoke_list.sh" --names)"; then
	echo "M0_SMOKE status=error step=list"
	exit 1
fi
mapfile -t SMOKES <<<"$list_names"

for name in "${SMOKES[@]}"; do
	run_smoke "$name"
done

echo "M0_SMOKE status=ok smokes=${#SMOKES[@]} log=$LOG_DIR"
