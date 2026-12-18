#!/usr/bin/env bash
# Procedural UI and city sound cues smoke (docs/100 B-138, docs/102).
#
# Runs the standalone headless contract twice in isolated XDG data dirs with
# the `sound_cues_smoke` profile and requires identical markers/synthesis
# digests: deterministic PCM synthesis, bounded cue set, cue mapping, UI and
# world triggers, Master mute/volume-0 gating (zero streams), On/Off default
# and persistence, profile isolation, pause/photo/frozen suppression, no
# save/checksum changes, keyboard/pad reachability, Reduced-motion instant
# Settings open, and EN/DE/pseudo bounded copy.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [[ ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	echo "GDExtension library missing; building debug..." >&2
	"$ROOT/scripts/build_godot_ext.sh" debug >/dev/null
fi
# Godot 4.7 can abort the first headless import in a clean worktree.
if [[ ! -d "$ROOT/godot/.godot" ]]; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1 || \
		"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi

SMOKE_DIR="$(mktemp -d)"
trap 'rm -rf "$SMOKE_DIR"' EXIT

run_smoke() {
	local label="$1"
	local xdg="$SMOKE_DIR/$label"
	mkdir -p "$xdg"
	local output status
	set +e
	output="$(XDG_DATA_HOME="$xdg" timeout 120s "$GODOT_BIN" --headless --path "$ROOT/godot" \
		res://sound_cues_smoke.tscn -- --sound-cues-smoke --profile sound_cues_smoke 2>&1)"
	status=$?
	set -e
	printf '%s\n' "$output" >&2
	if [[ $status -ne 0 ]]; then
		echo "Sound cues smoke failed ($label): Godot exited with status $status" >&2
		exit 1
	fi
	if grep -Fq '!base.ui.' <<<"$output"; then
		echo "Sound cues smoke failed ($label): missing translation key" >&2
		exit 1
	fi
	if grep -q '^SOUND_CUES_FAIL ' <<<"$output"; then
		echo "Sound cues smoke failed ($label): a check reported a failure" >&2
		exit 1
	fi
	local line synth
	line="$(grep '^SOUND_CUES status=' <<<"$output" | tail -1 || true)"
	if [[ ! "$line" =~ ^SOUND_CUES\ status=ok\ checks=[0-9]+\ synth=1\ ui=1\ place=1\ error=1\ completion=1\ mute=1\ off=1\ persist=1\ pause=1\ readonly=1\ pad=1\ i18n=1$ ]]; then
		echo "Sound cues contract mismatch ($label): ${line:-no marker}" >&2
		exit 1
	fi
	local volume_line
	volume_line="$(grep '^SOUND_CUE_VOLUME ' <<<"$output" | tail -1 || true)"
	if [[ ! "$volume_line" =~ ^SOUND_CUE_VOLUME\ status=ok\ checks=[0-9]+\ default=1\ clamp=1\ persist=1\ isolate=1\ apply=1\ zero=1\ off=1\ ui=1\ pad=1\ i18n=1$ ]]; then
		echo "Sound cue volume contract mismatch ($label): ${volume_line:-no marker}" >&2
		exit 1
	fi
	synth="$(grep '^SOUND_CUES_SYNTH ' <<<"$output" | tail -1 || true)"
	if [[ ! "$synth" =~ ^SOUND_CUES_SYNTH\ cues=8\ rate=22050\ total_bytes=[0-9]+\ max_ms=[0-9]+\ hash=[0-9a-f]{8}$ ]]; then
		echo "Sound cues synthesis marker mismatch ($label): ${synth:-no marker}" >&2
		exit 1
	fi
	if ! grep -qx 'SOUND_CUES_SMOKE status=ok' <<<"$output"; then
		echo "Sound cues smoke failed ($label): no SOUND_CUES_SMOKE status=ok" >&2
		exit 1
	fi
	printf '%s\n%s\n%s\n' "$line" "$volume_line" "$synth" >"$SMOKE_DIR/$label.markers"
}

run_smoke first
run_smoke second
if ! cmp -s "$SMOKE_DIR/first.markers" "$SMOKE_DIR/second.markers"; then
	echo "Sound cues smoke failed: markers differ between runs" >&2
	diff -u "$SMOKE_DIR/first.markers" "$SMOKE_DIR/second.markers" >&2 || true
	exit 1
fi
LINE="$(sed -n '1p' "$SMOKE_DIR/first.markers")"
VOLUME_LINE="$(sed -n '2p' "$SMOKE_DIR/first.markers")"
SYNTH="$(sed -n '3p' "$SMOKE_DIR/first.markers")"
printf '%s\n%s\n%s\n' "$LINE" "$VOLUME_LINE" "$SYNTH"
echo "SOUND_CUES_SMOKE OK"
