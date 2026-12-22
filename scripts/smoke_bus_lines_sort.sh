#!/usr/bin/env bash
# Deterministic bus lines overview Sort contract (Default, Name, Stops, Length)
# layered on the read-only line model in `godot/bus_lines.gd` (docs/56,
# docs/102).
#
# Builds the debug GDExtension when needed, imports once with the clean-worktree
# retry, runs `godot/bus_lines_sort_smoke.tscn` headless twice under isolated
# temp XDG_DATA_HOME dirs, requires the same pinned marker both times, and
# checks the EN/DE locale table.
#
# Success:
#   BUS_LINES_SORT status=ok checks=<n> default=1 name=1 stops=1 length=1 tie=1 display=1 export=1 focus=1 pad=1 i18n=1 readonly=1
#   BUS_LINES_SORT_SMOKE OK <marker>
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "Building debug GDExtension..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import in a clean worktree. Retry
# once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^BUS_LINES_SORT status=ok checks=[0-9]+ default=1 name=1 stops=1 length=1 tie=1 display=1 export=1 focus=1 pad=1 i18n=1 readonly=1$'

run_once() {
	local log="$1" data_dir="$2" output status marker
	mkdir -p "$data_dir"
	set +e
	output="$(XDG_DATA_HOME="$data_dir" timeout 240s "$GODOT_BIN" \
		--headless --fixed-fps 60 --path "$ROOT/godot" \
		res://bus_lines_sort_smoke.tscn 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Bus lines sort smoke failed: Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Bus lines sort smoke failed: missing translation key" >&2
		exit 1
	fi
	if ! grep -Fqx 'BUS_LINES_SORT_SMOKE status=ok' <<<"$output"; then
		echo "Bus lines sort smoke failed: no success marker" >&2
		exit 1
	fi
	marker="$(grep '^BUS_LINES_SORT status=' <<<"$output" | tail -1 || true)"
	if [[ -z "$marker" || ! "$marker" =~ $CONTRACT ]]; then
		echo "Bus lines sort smoke contract mismatch: ${marker:-no marker}" >&2
		exit 1
	fi
	printf '%s\n' "$marker" >"$log"
}

run_once "$SMOKE_DIR/first.marker" "$SMOKE_DIR/data_first"
run_once "$SMOKE_DIR/second.marker" "$SMOKE_DIR/data_second"
if ! cmp -s "$SMOKE_DIR/first.marker" "$SMOKE_DIR/second.marker"; then
	echo "Bus lines sort smoke failed: markers differ between runs" >&2
	echo "  first:  $(cat "$SMOKE_DIR/first.marker")" >&2
	echo "  second: $(cat "$SMOKE_DIR/second.marker")" >&2
	exit 1
fi

echo "Checking EN/DE locale table..."
LOCALE_OUTPUT="$("$ROOT/scripts/check_locale.sh" "$ROOT/godot/world_i18n.gd")"
printf '%s\n' "$LOCALE_OUTPUT"
if ! grep -Fq 'status=ok' <<<"$LOCALE_OUTPUT"; then
	echo "Bus lines sort smoke failed: locale table is not green" >&2
	exit 1
fi

echo "BUS_LINES_SORT_SMOKE OK $(cat "$SMOKE_DIR/first.marker")"
