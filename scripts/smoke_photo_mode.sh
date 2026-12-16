#!/usr/bin/env bash
# Photo mode contract (docs/102 §4, docs/100 F-4y).
#
# Boots the live world scene headless and asserts:
#   - every HUD/overlay/outline layer hides and the prior mixed visibility
#     state (including a HUD the player had hidden) is restored exactly;
#   - the simulation clock is frozen while the mode is active and resumes at
#     the remembered 2x rate on exit;
#   - the camera stays live and every build/edit path is refused;
#   - F12 writes user://screenshots/<city>-<day>-<tick>-<stamp>.png with
#     nonzero bytes, a never-overwriting timestamped name, the hint and the
#     `Photos · N` counter hidden for the capture, and a toast naming the file;
#   - the gallery (L / pad Y) lists the newest 24 thumbnails, navigates with
#     arrows/pad, previews, deletes only after a Cancel-default confirmation,
#     skips a corrupt PNG, and treats zero photos and a missing folder as
#     normal states;
#   - pad L3 toggles the mode;
#   - Z/X and pad LB/RB scrub a photo-only time of day (one hour, wrapping
#     midnight) that stages only the day/night presentation (sun, ambient,
#     procedural sky gradient), leaves the simulation clock, saves, and core
#     checksums untouched, still scrubs while day_night is Off, hides its
#     readout for captures, and restores the normal/pinned state on exit and
#     cleanup;
#   - the deterministic render checksum is unchanged while the mode is off.
#
# Prints exactly:
#   PHOTO_MODE status=ok checks=<n> hide=1 freeze=1 camera=1 edit=1 shot=1 restore=1 pad=1
#   PHOTO_FILTERS status=ok checks=<n> cycle=1 restore=1 caption=1 i18n=1 instant=1
#   PHOTO_GALLERY status=ok checks=<n> capture=1 list=1 nav=1 delete=1 cancel=1 corrupt=1 pad=1 i18n=1
#   PHOTO_TIME status=ok checks=<n> day=1 night=1 readonly=1 restore=1 capture=1 i18n=1 pad=1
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
if ! "$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null 2>&1; then
	"$GODOT_BIN" --headless --path "$ROOT/godot" --import >/dev/null
fi
set +e
OUTPUT="$(timeout 180s "$GODOT_BIN" --headless --fixed-fps 60 --path "$ROOT/godot" \
	res://world_placement.tscn -- --photo-smoke 2>&1)"
GODOT_STATUS=$?
set -e
printf '%s\n' "$OUTPUT"
if [[ $GODOT_STATUS -ne 0 ]]; then
	echo "Photo mode smoke failed: Godot exited with status $GODOT_STATUS" >&2
	exit 1
fi
LINE="$(grep '^PHOTO_MODE ' <<<"$OUTPUT" | tail -1 || true)"
CONTRACT='^PHOTO_MODE status=ok checks=[0-9]+ hide=1 freeze=1 camera=1 edit=1 shot=1 restore=1 pad=1$'
if [[ ! "$LINE" =~ $CONTRACT ]]; then
	echo "Photo mode contract mismatch: ${LINE:-no marker}" >&2
	exit 1
fi
FILTER_LINE="$(grep '^PHOTO_FILTERS ' <<<"$OUTPUT" | tail -1 || true)"
FILTER_CONTRACT='^PHOTO_FILTERS status=ok checks=[0-9]+ cycle=1 restore=1 caption=1 i18n=1 instant=1$'
if [[ ! "$FILTER_LINE" =~ $FILTER_CONTRACT ]]; then
	echo "Photo filter contract mismatch: ${FILTER_LINE:-no marker}" >&2
	exit 1
fi
LENS_LINE="$(grep '^PHOTO_LENS ' <<<"$OUTPUT" | tail -1 || true)"
LENS_CONTRACT='^PHOTO_LENS status=ok checks=[0-9]+ fov=1 tilt=1 clamp=1 restore=1 i18n=1$'
if [[ ! "$LENS_LINE" =~ $LENS_CONTRACT ]]; then
	echo "Photo lens contract mismatch: ${LENS_LINE:-no marker}" >&2
	exit 1
fi
GALLERY_LINE="$(grep '^PHOTO_GALLERY ' <<<"$OUTPUT" | tail -1 || true)"
GALLERY_CONTRACT='^PHOTO_GALLERY status=ok checks=[0-9]+ capture=1 list=1 nav=1 delete=1 cancel=1 corrupt=1 pad=1 i18n=1$'
if [[ ! "$GALLERY_LINE" =~ $GALLERY_CONTRACT ]]; then
	echo "Photo gallery contract mismatch: ${GALLERY_LINE:-no marker}" >&2
	exit 1
fi
TIME_LINE="$(grep '^PHOTO_TIME ' <<<"$OUTPUT" | tail -1 || true)"
TIME_CONTRACT='^PHOTO_TIME status=ok checks=[0-9]+ day=1 night=1 readonly=1 restore=1 capture=1 i18n=1 pad=1$'
if [[ ! "$TIME_LINE" =~ $TIME_CONTRACT ]]; then
	echo "Photo time scrub contract mismatch: ${TIME_LINE:-no marker}" >&2
	exit 1
fi
echo "$LINE"
echo "$FILTER_LINE"
echo "$LENS_LINE"
echo "$GALLERY_LINE"
echo "$TIME_LINE"
echo "PHOTO_MODE_SMOKE status=ok"
