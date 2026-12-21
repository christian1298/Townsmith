#!/usr/bin/env bash
# Collect a local support bundle for a Townsmith bug report.
#
# Usage:
#   ./scripts/collect_logs.sh [output-directory] [--include-saves] [--no-archive]
#                             [--log <path>] [--json]
#
# By default the bundle contains environment/build data, the settings file, a
# save-slot inventory (names and sizes only), the latest playtest report/log if
# present, and any log files passed with --log <path>. Save JSON is NEVER
# copied unless --include-saves is explicit. --json prints one deterministic
# compact JSON summary on stdout instead of the LOG_BUNDLE marker.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT=""
OUT_SET=0
INCLUDE_SAVES=0
ARCHIVE=1
JSON=0
LOG_ARGS=()

usage_error() {
	echo "collect_logs: $1" >&2
	exit 2
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--include-saves) INCLUDE_SAVES=1; shift ;;
		--no-archive) ARCHIVE=0; shift ;;
		--json)
			[[ "$JSON" -eq 0 ]] || usage_error "duplicate --json"
			JSON=1
			shift
			;;
		--json=*) usage_error "--json does not take a value" ;;
		--log)
			[[ $# -ge 2 ]] || usage_error "--log needs a path"
			LOG_ARGS+=("$2"); shift 2 ;;
		--help|-h)
			sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			exit 0 ;;
		-*) usage_error "unknown option: $1" ;;
		*)
			[[ "$OUT_SET" -eq 0 ]] || usage_error "unexpected argument: $1"
			OUT="$1"
			OUT_SET=1
			shift
			;;
	esac
done

if [[ "$OUT_SET" -eq 0 ]]; then
	OUT="$ROOT/log_bundles/$STAMP"
fi

STAGE="collect"
ERROR_CODE="collection_failed"
OUT_JSON="$OUT"
EMITTED=0

emit_error_json() {
	local rc="$1"
	python3 - "$OUT_JSON" "$INCLUDE_SAVES" "$ARCHIVE" "$STAGE" "$ERROR_CODE" "$rc" <<'PY'
import json
import sys

out, saves, archive, stage, code, rc = sys.argv[1:]
doc = {
    "archive": archive == "1",
    "bundle": None,
    "error": {
        "code": code,
        "exit": int(rc),
        "stage": stage,
    },
    "file_bytes": None,
    "file_count": None,
    "include_saves": saves == "1",
    "manifest": None,
    "manifest_sha256": None,
    "output": out or None,
    "status": "error",
}
print(json.dumps(doc, sort_keys=True, separators=(",", ":"), ensure_ascii=False))
PY
}

on_error() {
	local rc=$?
	trap - ERR
	if [[ "$JSON" -eq 1 && "$EMITTED" -eq 0 ]]; then
		EMITTED=1
		emit_error_json "$rc" || true
	fi
	exit "$rc"
}
trap on_error ERR

emit_success_json() {
	python3 - "$OUT" "$BUNDLE" "$OUT/manifest.json" "$INCLUDE_SAVES" "$ARCHIVE" <<'PY'
import hashlib
import json
import sys

out_path, bundle_path, manifest_path, saves, archive = sys.argv[1:]
with open(manifest_path, "rb") as handle:
    raw = handle.read()
manifest = json.loads(raw.decode("utf-8"))
files = manifest["files"]
doc = {
    "archive": archive == "1",
    "bundle": bundle_path,
    "error": None,
    "file_bytes": sum(entry["bytes"] for entry in files),
    "file_count": len(files),
    "include_saves": saves == "1",
    "manifest": manifest_path,
    "manifest_sha256": hashlib.sha256(raw).hexdigest(),
    "output": out_path,
    "status": "ok",
}
print(json.dumps(doc, sort_keys=True, separators=(",", ":"), ensure_ascii=False))
PY
}

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
OUT_JSON="$OUT"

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
STAGE="manifest"
ERROR_CODE="manifest_failed"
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

STAGE="archive"
ERROR_CODE="archive_failed"
BUNDLE="$OUT"
if [[ $ARCHIVE -eq 1 ]]; then
	BUNDLE="$OUT.tar.gz"
	tar -czf "$BUNDLE" -C "$(dirname "$OUT")" "$(basename "$OUT")"
fi

STAGE="summary"
ERROR_CODE="summary_failed"
if [[ $JSON -eq 1 ]]; then
	emit_success_json || {
		rc=$?
		trap - ERR
		EMITTED=1
		emit_error_json "$rc" || true
		exit "$rc"
	}
else
	echo "LOG_BUNDLE status=ok path=$BUNDLE"
fi
trap - ERR
