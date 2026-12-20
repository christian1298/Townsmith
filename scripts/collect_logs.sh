#!/usr/bin/env bash
# Collect a local support bundle for a Townsmith bug report.
#
# Usage:
#   ./scripts/collect_logs.sh [output-directory] [--include-saves] [--no-archive]
#
# By default the bundle contains environment/build data, the settings file, a
# save-slot inventory (names and sizes only), the latest playtest report/log if
# present, and any log files passed with --log <path>. Save JSON is NEVER
# copied unless --include-saves is explicit.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT="${1:-$ROOT/log_bundles/$STAMP}"
INCLUDE_SAVES=0
ARCHIVE=1
LOG_ARGS=()

while [[ $# -gt 0 ]]; do
	case "$1" in
		--include-saves) INCLUDE_SAVES=1; shift ;;
		--no-archive) ARCHIVE=0; shift ;;
		--log)
			[[ $# -ge 2 ]] || { echo "--log needs a path" >&2; exit 2; }
			LOG_ARGS+=("$2"); shift 2 ;;
		--help|-h)
			sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			exit 0 ;;
		*) OUT="$1"; shift ;;
	esac
done

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

# Resolve the Godot user data directory without guessing the platform.
USER_DIR="${TOWNSMITH_USER_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/godot/app_userdata/Townsmith Phase 0}"
SAVE_DIR="$USER_DIR/world_placement"
SETTINGS="$USER_DIR/settings.cfg"

{
	echo "collected_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
	echo "host=$(uname -srm)"
	echo "git_commit=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
	echo "git_branch=$(git -C "$ROOT" branch --show-current 2>/dev/null || echo unknown)"
	echo "godot=${GODOT:-godot}"
	if command -v "${GODOT:-godot}" >/dev/null 2>&1; then
		echo "godot_version=$("${GODOT:-godot}" --version 2>/dev/null | head -1)"
	else
		echo "godot_version=not-found"
	fi
	echo "user_dir=$USER_DIR"
	echo "settings=$SETTINGS"
	echo "save_dir=$SAVE_DIR"
} > "$OUT/environment.txt"

if [[ -f "$SETTINGS" ]]; then
	cp "$SETTINGS" "$OUT/settings.cfg"
fi

{
	echo "# Save slot inventory (names, sizes, checksums; no save JSON copied)"
	for slot in "$SAVE_DIR"/slots/slot-*.json "$SAVE_DIR/world.json"; do
		[[ -f "$slot" ]] || continue
		size="$(wc -c < "$slot" | tr -d ' ')"
		sum="$(sha256sum "$slot" | cut -d' ' -f1)"
		echo "$(basename "$slot") size=$size sha256=$sum"
	done
} > "$OUT/saves.txt"

if [[ $INCLUDE_SAVES -eq 1 && -d "$SAVE_DIR" ]]; then
	mkdir -p "$OUT/saves"
	cp -R "$SAVE_DIR"/slots "$OUT/saves/" 2>/dev/null || true
	[[ -f "$SAVE_DIR/world.json" ]] && cp "$SAVE_DIR/world.json" "$OUT/saves/"
	echo "WARNING: save JSON included by request; review names before sharing." > "$OUT/PRIVACY.txt"
fi

# Latest playtest session: markdown and log only, not the raw event JSON.
for pattern in "$ROOT/playtest_sessions" "$ROOT/editor_playtest_sessions" "$ROOT/full_playtest_sessions"; do
	[[ -d "$pattern" ]] || continue
	latest="$(find "$pattern" -mindepth 1 -maxdepth 1 -type d | sort | tail -1 || true)"
	[[ -n "$latest" ]] || continue
	name="$(basename "$pattern")"
	mkdir -p "$OUT/$name"
	(
		cd "$pattern"
		find "$(basename "$latest")" -maxdepth 3 -type f \( -name '*.md' -o -name 'godot.log' -o -name 'editor_metrics.json' \) \
			-exec cp --parents {} "$OUT/$name/" \;
	) 2>/dev/null || true
done

for log in "${LOG_ARGS[@]}"; do
	if [[ -f "$log" ]]; then
		cp "$log" "$OUT/$(basename "$log")"
	fi
done

echo "Townsmith support bundle" > "$OUT/README.txt"
echo "Start with environment.txt and saves.txt; attach godot.log if present." >> "$OUT/README.txt"
echo "Do not share settings.cfg or saves publicly without review." >> "$OUT/README.txt"
echo "manifest.json lists every bundled file with its byte size and SHA-256." >> "$OUT/README.txt"

# Deterministic inventory of the completed bundle. Regular files only (symlinks
# are neither followed nor listed), manifest.json excludes itself, and only
# relative paths/sizes/hashes are recorded: no absolute paths or timestamps.
python3 - "$OUT" <<'PY'
import hashlib
import json
import os
import stat
import sys

root = sys.argv[1]
entries = []
for dirpath, dirnames, filenames in os.walk(root, topdown=True, followlinks=False):
    dirnames[:] = sorted(
        name for name in dirnames
        if not os.path.islink(os.path.join(dirpath, name))
    )
    for name in sorted(filenames):
        full = os.path.join(dirpath, name)
        try:
            st = os.lstat(full)
        except OSError:
            continue
        if not stat.S_ISREG(st.st_mode):
            continue
        rel = os.path.relpath(full, root).replace(os.sep, "/")
        if rel == "manifest.json":
            continue
        digest = hashlib.sha256()
        with open(full, "rb") as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                digest.update(chunk)
        entries.append({
            "path": rel,
            "bytes": st.st_size,
            "sha256": digest.hexdigest(),
        })
entries.sort(key=lambda entry: entry["path"])
manifest = {
    "format": "townsmith.log_bundle.manifest",
    "version": 1,
    "files": entries,
}
with open(os.path.join(root, "manifest.json"), "w", encoding="utf-8", newline="\n") as handle:
    handle.write(json.dumps(manifest, sort_keys=True, indent=2, ensure_ascii=False) + "\n")
PY

if [[ $ARCHIVE -eq 1 ]]; then
	tar -czf "$OUT.tar.gz" -C "$(dirname "$OUT")" "$(basename "$OUT")"
	echo "LOG_BUNDLE status=ok path=$OUT.tar.gz"
else
	echo "LOG_BUNDLE status=ok path=$OUT"
fi
