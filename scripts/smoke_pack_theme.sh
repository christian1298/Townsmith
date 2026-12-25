#!/usr/bin/env bash
# Data-only UI theme overrides from resource packs (docs/06 §6.5).
#
# Imports once (with the usual single retry for a clean worktree), then runs
# `godot/pack_theme_smoke.tscn` twice under isolated XDG directories. Both runs
# must print the same deterministic markers:
#
#   PACK_THEME status=ok checks=<n> valid=1 merge=1 invalid=1 base=1 unload=1 deterministic=1
#   PACK_THEME_LAYER tokens=<n> checksum=<16 hex>
#
# The scene loads real fixture packs through the real resource-pack stack and
# applies the merged layer to the UiTheme autoload. It covers a valid override,
# per-token merge precedence, unknown key / bad hex / wrong type / out-of-range
# rejection with a bounded diagnostic, the base theme with no pack, unload
# restoring the base theme, and determinism. No display or human input is
# required.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

CONTRACT='^PACK_THEME status=ok checks=[0-9]+ valid=1 merge=1 invalid=1 base=1 unload=1 deterministic=1$'
LAYER='^PACK_THEME_LAYER tokens=[0-9]+ checksum=[0-9a-f]{16}$'

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

# One isolated run. `$1` is the run label, `$2` its private XDG root.
run_once() {
	local label="$1"
	local home="$2"
	local output
	local godot_status
	mkdir -p "$home/data" "$home/config" "$home/cache"
	set +e
	output="$(
		XDG_DATA_HOME="$home/data" \
		XDG_CONFIG_HOME="$home/config" \
		XDG_CACHE_HOME="$home/cache" \
		timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" res://pack_theme_smoke.tscn 2>&1
	)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Pack theme smoke failed ($label): Godot exited with status $godot_status" >&2
		exit 1
	fi

	grep '^PACK_THEME' <<<"$output" || true
}

MARKERS_A="$(run_once first "$SMOKE_DIR/first")"
MARKERS_B="$(run_once second "$SMOKE_DIR/second")"

STATUS_LINE="$(grep '^PACK_THEME status=' <<<"$MARKERS_A" | tail -1 || true)"
if [[ -z "$STATUS_LINE" ]]; then
	echo "Pack theme smoke failed: no PACK_THEME status marker" >&2
	exit 1
fi
if [[ ! "$STATUS_LINE" =~ $CONTRACT ]]; then
	echo "Pack theme smoke contract mismatch: $STATUS_LINE" >&2
	exit 1
fi
LAYER_LINE="$(grep '^PACK_THEME_LAYER ' <<<"$MARKERS_A" | tail -1 || true)"
if [[ ! "$LAYER_LINE" =~ $LAYER ]]; then
	echo "Pack theme layer marker mismatch: ${LAYER_LINE:-no marker}" >&2
	exit 1
fi
if [[ "$MARKERS_A" != "$MARKERS_B" ]]; then
	echo "Pack theme smoke is not deterministic: the two isolated runs differ" >&2
	diff <(printf '%s\n' "$MARKERS_A") <(printf '%s\n' "$MARKERS_B") >&2 || true
	exit 1
fi

printf '%s\n' "$STATUS_LINE"
printf '%s\n' "$LAYER_LINE"
echo "PACK_THEME_SMOKE status=ok runs=2"
