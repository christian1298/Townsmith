#!/usr/bin/env bash
# Headless deterministic smoke for the standalone read-only content browser
# (`godot/content_browser.tscn`, docs/93, docs/100 B-343).
#
# Drives the real Godot bridge and the committed `content/mods` `copper:age`
# pack: no-live-pack state first, live-pack seeding in the smoke only, pack
# identity, all six kinds + All counts/order/single-read parity, row details,
# bounded cursor paging forward/back with exact-limit and short pages,
# whole-kind search/filter paging/cap/matching + InputEventKey isolation,
# Copy/Export TSV bounds/escaping/missing markers/atomic write/honest clipboard
# + IO failures (only content_browser.tsv allowed in the injected export dir),
# empty/missing/error states, read-only/no-file-write checks, clear-to-base,
# EN/DE/pseudo bounds, RTL mirror/restore, focus/gamepad/keyboard flow, 200%
# layout overflow, and theme replay. Runs twice under isolated XDG dirs and
# requires identical deterministic output and export file hash:
#
#   CONTENT_BROWSER status=ok checks=<n> pack=copper:age version=0.1.0 kinds=6 all=11 parity=1 paging=1 search=1 copy=1 export=1 missing=1 empty=1 error=1 readonly=1 a11y=1 rtl=1 layout=1 locale=1
#   CONTENT_BROWSER_SMOKE OK
#
# Set GODOT=/path/to/godot when Godot is not on PATH.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# The project imports its GDExtension. Build only when the library is missing.
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "Building debug GDExtension..."
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi

# Godot 4.7 can abort the first headless import while creating the project
# cache in a clean worktree. Retry once; a real failure still fails.
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

TMP_ROOT="${TMPDIR:-/tmp/opencode}"
mkdir -p "$TMP_ROOT"
SMOKE_DIR="$(mktemp -d "$TMP_ROOT/townsmith-content-browser.XXXXXX")"
trap 'rm -rf "$SMOKE_DIR"' EXIT

CONTRACT='^CONTENT_BROWSER status=ok checks=[0-9]+ pack=copper:age version=0\.1\.0 kinds=6 all=11 parity=1 paging=1 search=1 copy=1 export=1 missing=1 empty=1 error=1 readonly=1 a11y=1 rtl=1 layout=1 locale=1$'

run_smoke() {
	local label="$1"
	local log="$2"
	local marker_file="$3"
	local run_dir="$SMOKE_DIR/$label"
	local xdg="$run_dir/xdg"
	local export_dir="$run_dir/exports"
	mkdir -p "$xdg" "$export_dir"
	local output
	local godot_status
	set +e
	output="$(LC_ALL=C LANG=C XDG_DATA_HOME="$xdg" timeout 180s \
		"$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://content_browser_smoke.tscn -- --export-dir "$export_dir" 2>&1)"
	godot_status=$?
	set -e
	printf '%s\n' "$output" >&2

	if [[ $godot_status -ne 0 ]]; then
		echo "Content browser smoke failed ($label): Godot exited with status $godot_status" >&2
		exit 1
	fi
	if grep -Eq 'SCRIPT ERROR|Parse Error|Failed to load script' <<<"$output"; then
		echo "Content browser smoke failed ($label): Godot reported a script error" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Content browser smoke failed ($label): a missing translation key leaked" >&2
		exit 1
	fi
	if grep -Eq '^CONTENT_BROWSER status=fail|^CONTENT_BROWSER_FAILURES' <<<"$output"; then
		echo "Content browser smoke failed ($label): a failure marker was printed" >&2
		exit 1
	fi

	local count
	count="$(grep -c -E '^CONTENT_BROWSER status=' <<<"$output" || true)"
	if [[ "$count" != "1" ]]; then
		echo "Content browser smoke failed ($label): expected exactly one CONTENT_BROWSER status marker, got $count" >&2
		exit 1
	fi
	local marker
	marker="$(grep -E '^CONTENT_BROWSER status=' <<<"$output" | tail -1)"
	if [[ ! "$marker" =~ $CONTRACT ]]; then
		echo "Content browser smoke contract mismatch ($label): $marker" >&2
		exit 1
	fi
	if ! grep -qE '^CONTENT_BROWSER_SMOKE OK$' <<<"$output"; then
		echo "Content browser smoke failed ($label): missing CONTENT_BROWSER_SMOKE OK" >&2
		exit 1
	fi

	# The read-only panel must not write settings, saves, or any other user
	# file; Godot's own log is the only allowed file under the isolated XDG dir.
	local stray
	stray="$(find "$xdg" -type f ! -path '*/logs/*' -print || true)"
	if [[ -n "$stray" ]]; then
		echo "Content browser smoke failed ($label): unexpected user file written: $stray" >&2
		exit 1
	fi
	# The only exported file is the injected temp content_browser.tsv; no
	# `.tmp` sibling or stray file may remain there.
	local exported_files
	exported_files="$(find "$export_dir" -type f -printf '%P\n' | LC_ALL=C sort || true)"
	if [[ "$exported_files" != "content_browser.tsv" ]]; then
		echo "Content browser smoke failed ($label): unexpected export files: ${exported_files:-none}" >&2
		exit 1
	fi
	if [[ ! -s "$export_dir/content_browser.tsv" ]]; then
		echo "Content browser smoke failed ($label): exported content_browser.tsv missing or empty" >&2
		exit 1
	fi
	printf '%s\n' "$(sha256sum "$export_dir/content_browser.tsv" | cut -d' ' -f1)" >"$run_dir/export.sha256"

	grep '^CONTENT_BROWSER' <<<"$output" >"$log" || true
	printf '%s\n' "$marker" >"$marker_file"
}

run_smoke first "$SMOKE_DIR/first.txt" "$SMOKE_DIR/first.marker"
run_smoke second "$SMOKE_DIR/second.txt" "$SMOKE_DIR/second.marker"

FIRST_MARKER="$(cat "$SMOKE_DIR/first.marker")"
SECOND_MARKER="$(cat "$SMOKE_DIR/second.marker")"

if [[ "$FIRST_MARKER" != "$SECOND_MARKER" ]]; then
	echo "Content browser smoke failed: markers differ between runs" >&2
	echo "  first:  $FIRST_MARKER" >&2
	echo "  second: $SECOND_MARKER" >&2
	exit 1
fi

if ! diff -u "$SMOKE_DIR/first.txt" "$SMOKE_DIR/second.txt"; then
	echo "Content browser smoke failed: deterministic output differs" >&2
	exit 1
fi
if ! diff -u "$SMOKE_DIR/first/export.sha256" "$SMOKE_DIR/second/export.sha256"; then
	echo "Content browser smoke failed: deterministic export file differs" >&2
	exit 1
fi

echo "$SECOND_MARKER"
echo "CONTENT_BROWSER_SMOKE OK"
