#!/usr/bin/env bash
# Regression self-test for the local repo tooling bug-hunt fixes:
# TOOL-01 run.sh recovery hint + docs, TOOL-02 CARGO_TARGET_DIR,
# TOOL-03 atomic GDExtension replacement, TOOL-04 collect_logs bundle layout,
# TOOL-05 deterministic support-bundle manifest inventory.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CHECKS=0

check() {
	CHECKS=$((CHECKS + 1))
	if ! "$@"; then
		echo "REPO_TOOLING_SMOKE status=error failed_check=$*" >&2
		exit 1
	fi
}

# TOOL-01: docs entry and run.sh build-failure hint.
check grep -q "Corrupted Cargo target cache" "$ROOT/docs/103 - Troubleshooting and Support Bundles.md"
REPO1="$TMP/repo-run"
mkdir -p "$REPO1/scripts"
cp "$ROOT/run.sh" "$REPO1/run.sh"
cat > "$REPO1/scripts/build_godot_ext.sh" <<'SH'
#!/usr/bin/env bash
echo "simulated E0463/SIGBUS build failure" >&2
exit 1
SH
chmod +x "$REPO1/scripts/build_godot_ext.sh"
set +e
RUN_OUT="$(GODOT=/bin/true bash "$REPO1/run.sh" 2>&1)"
RUN_RC=$?
set -e
check test "$RUN_RC" -ne 0
check grep -q "Cargo target cache may be corrupted" <<<"$RUN_OUT"
check grep -q "cargo clean --manifest-path" <<<"$RUN_OUT"
check grep -q "CARGO_TARGET_DIR" <<<"$RUN_OUT"

# TOOL-02/03: target-dir resolution, missing-artifact error, atomic replace.
BIN="$TMP/bin"
mkdir -p "$BIN"
cat > "$BIN/cargo" <<'SH'
#!/usr/bin/env bash
td="${CARGO_TARGET_DIR:-target}"
if [[ "$td" != /* ]]; then
	td="$PWD/$td"
fi
if [[ "${1:-}" == "metadata" ]]; then
	mkdir -p "$td"
	printf '{"target_directory":"%s"}\n' "$td"
	exit 0
fi
mode="debug"
for arg in "$@"; do
	if [[ "$arg" == "--release" ]]; then
		mode="release"
	fi
done
if [[ -n "${FAKE_NO_ARTIFACT:-}" ]]; then
	exit 0
fi
mkdir -p "$td/$mode"
printf 'new-library-%s' "$mode" > "$td/$mode/libtownsmith_core.so"
chmod 755 "$td/$mode/libtownsmith_core.so"
SH
chmod +x "$BIN/cargo"

REPO2="$TMP/repo-ext"
mkdir -p "$REPO2/scripts" "$REPO2/godot/bin"
cp "$ROOT/scripts/build_godot_ext.sh" "$REPO2/scripts/build_godot_ext.sh"
: > "$REPO2/Cargo.toml"
DEST="$REPO2/godot/bin/libtownsmith_core.so"
printf 'old-library' > "$DEST"
chmod 755 "$DEST"
OLD_INODE="$(stat -c %i "$DEST")"
exec 9<"$DEST"
BUILD_OUT="$(cd "$REPO2" && PATH="$BIN:$PATH" CARGO_TARGET_DIR="$TMP/external-target" bash scripts/build_godot_ext.sh debug)"
OLD_TEXT="$(cat <&9)"
exec 9<&-
check grep -q "Copied $TMP/external-target/debug/libtownsmith_core.so ->" <<<"$BUILD_OUT"
check test "$(cat "$DEST")" = "new-library-debug"
check test "$(stat -c %i "$DEST")" != "$OLD_INODE"
check test "$OLD_TEXT" = "old-library"

# Relative CARGO_TARGET_DIR is resolved the same way Cargo resolves it.
REL_OUT="$(cd "$REPO2" && PATH="$BIN:$PATH" CARGO_TARGET_DIR=relative-target bash scripts/build_godot_ext.sh release)"
check grep -q "Copied $REPO2/relative-target/release/libtownsmith_core.so ->" <<<"$REL_OUT"
check test "$(cat "$DEST")" = "new-library-release"

# TOWNSMITH_REUSE_EXT reuses a fresh debug artifact without invoking cargo,
# but still rebuilds once a Rust source is newer than the copied library.
REPO3="$TMP/repo-ext-reuse"
mkdir -p "$REPO3/scripts" "$REPO3/godot/bin" "$REPO3/crates/demo/src"
cp "$ROOT/scripts/build_godot_ext.sh" "$REPO3/scripts/build_godot_ext.sh"
: > "$REPO3/Cargo.toml"
: > "$REPO3/Cargo.lock"
: > "$REPO3/crates/demo/src/lib.rs"
ERROR_BIN="$TMP/bin-error"
mkdir -p "$ERROR_BIN"
cat > "$ERROR_BIN/cargo" <<'SH'
#!/usr/bin/env bash
echo "cargo should not run when the extension is reusable" >&2
exit 99
SH
chmod +x "$ERROR_BIN/cargo"
REUSE_DEST="$REPO3/godot/bin/libtownsmith_core.so"
printf 'cached-debug' > "$REUSE_DEST"
chmod 755 "$REUSE_DEST"
touch "$REUSE_DEST"
REUSE_OUT="$(cd "$REPO3" && PATH="$ERROR_BIN:$PATH" TOWNSMITH_REUSE_EXT=1 bash scripts/build_godot_ext.sh debug 2>&1)"
check test "$(cat "$REUSE_DEST")" = "cached-debug"
check test -z "$REUSE_OUT"
touch -d '2030-01-01 00:00:00 UTC' "$REPO3/crates/demo/src/lib.rs"
REBUILD_OUT="$(cd "$REPO3" && PATH="$BIN:$PATH" TOWNSMITH_REUSE_EXT=1 CARGO_TARGET_DIR="$TMP/reuse-target" bash scripts/build_godot_ext.sh debug)"
check test "$(cat "$REUSE_DEST")" = "new-library-debug"
check grep -q "Copied $TMP/reuse-target/debug/libtownsmith_core.so ->" <<<"$REBUILD_OUT"

# Missing artifact fails cleanly and leaves the existing destination intact.
set +e
MISSING_OUT="$(cd "$REPO2" && PATH="$BIN:$PATH" FAKE_NO_ARTIFACT=1 CARGO_TARGET_DIR="$TMP/missing-target" bash scripts/build_godot_ext.sh debug 2>&1)"
MISSING_RC=$?
set -e
check test "$MISSING_RC" -ne 0
check grep -q "Built GDExtension library not found: $TMP/missing-target/debug/libtownsmith_core.so" <<<"$MISSING_OUT"
check test "$(cat "$DEST")" = "new-library-release"
check bash -c '! compgen -G "$1/godot/bin/.libtownsmith_core.so.*" >/dev/null' _ "$REPO2"

# TOOL-04: playtest files stay directly under the session directory in the bundle.
REPO4="$TMP/repo-logs"
SESSION="20261219T000000Z"
EDITOR_SESSION="20261219T000001Z"
mkdir -p "$REPO4/scripts" "$REPO4/playtest_sessions/$SESSION" "$REPO4/editor_playtest_sessions/$EDITOR_SESSION"
cp "$ROOT/scripts/collect_logs.sh" "$REPO4/scripts/collect_logs.sh"
printf '# report\n' > "$REPO4/playtest_sessions/$SESSION/playtest_session.md"
printf 'godot log\n' > "$REPO4/playtest_sessions/$SESSION/godot.log"
printf '{}\n' > "$REPO4/editor_playtest_sessions/$EDITOR_SESSION/editor_metrics.json"
OUT4="$TMP/bundle"
TOWNSMITH_USER_DIR="$TMP/user" bash "$REPO4/scripts/collect_logs.sh" "$OUT4" --no-archive >"$TMP/collect.out"
check test -f "$OUT4/playtest_sessions/$SESSION/playtest_session.md"
check test -f "$OUT4/playtest_sessions/$SESSION/godot.log"
check test -f "$OUT4/editor_playtest_sessions/$EDITOR_SESSION/editor_metrics.json"
check test ! -e "$OUT4/playtest_sessions/tmp"
check test ! -e "$OUT4/editor_playtest_sessions/tmp"
check grep -q "^LOG_BUNDLE status=ok path=$OUT4$" "$TMP/collect.out"

# TOOL-05: deterministic manifest.json inventory at the bundle root.
cat > "$TMP/validate_manifest.py" <<'PY'
import hashlib
import json
import os
import stat
import sys

root = sys.argv[1]
required = sys.argv[2:]
manifest_path = os.path.join(root, "manifest.json")
raw = open(manifest_path, "rb").read()
expected_raw = (
    json.dumps(
        json.loads(raw.decode("utf-8")),
        sort_keys=True,
        indent=2,
        ensure_ascii=False,
    ) + "\n"
).encode("utf-8")
if raw != expected_raw:
    raise SystemExit("manifest is not canonical sorted JSON with trailing newline")
manifest = json.loads(raw.decode("utf-8"))
if set(manifest) != {"format", "version", "files"}:
    raise SystemExit(f"unexpected top-level keys: {sorted(manifest)}")
if manifest["format"] != "townsmith.log_bundle.manifest":
    raise SystemExit("unexpected manifest format")
if manifest["version"] != 1:
    raise SystemExit("unexpected manifest version")
entries = manifest["files"]
if not isinstance(entries, list):
    raise SystemExit("files is not a list")
paths = []
for entry in entries:
    if set(entry) != {"path", "bytes", "sha256"}:
        raise SystemExit(f"unexpected entry keys: {sorted(entry)}")
    path = entry["path"]
    if not isinstance(path, str) or not path or path.startswith("/"):
        raise SystemExit(f"non-relative path: {path!r}")
    if path == "manifest.json":
        raise SystemExit("manifest includes itself")
    parts = path.split("/")
    if any(part in ("", ".", "..") for part in parts) or "\\" in path:
        raise SystemExit(f"unsafe path: {path!r}")
    digest = entry["sha256"]
    if not isinstance(digest, str) or len(digest) != 64 or digest != digest.lower():
        raise SystemExit(f"bad sha256: {digest!r}")
    if not isinstance(entry["bytes"], int) or entry["bytes"] < 0:
        raise SystemExit(f"bad byte size: {entry['bytes']!r}")
    paths.append(path)
if paths != sorted(paths) or len(paths) != len(set(paths)):
    raise SystemExit("paths are not strictly sorted")
actual = {}
for dirpath, dirnames, filenames in os.walk(root, topdown=True, followlinks=False):
    dirnames[:] = [
        name for name in dirnames
        if not os.path.islink(os.path.join(dirpath, name))
    ]
    for name in filenames:
        full = os.path.join(dirpath, name)
        st = os.lstat(full)
        if not stat.S_ISREG(st.st_mode):
            continue
        rel = os.path.relpath(full, root).replace(os.sep, "/")
        if rel == "manifest.json":
            continue
        digest = hashlib.sha256()
        with open(full, "rb") as handle:
            for chunk in iter(lambda: handle.read(1024 * 1024), b""):
                digest.update(chunk)
        actual[rel] = {"path": rel, "bytes": st.st_size, "sha256": digest.hexdigest()}
listed = {entry["path"]: entry for entry in entries}
if listed != actual:
    missing = sorted(set(actual) - set(listed))
    extra = sorted(set(listed) - set(actual))
    changed = sorted(p for p in set(actual) & set(listed) if actual[p] != listed[p])
    raise SystemExit(f"inventory mismatch missing={missing} extra={extra} changed={changed}")
for path in required:
    if path not in listed:
        raise SystemExit(f"required path missing from manifest: {path!r}")
PY

REPO5="$TMP/repo-manifest"
SESSION5="20261219T000002Z"
WEIRD_LOG_NAME='weird log "q" #1 café.log'
USER5="$TMP/user-manifest"
OUT5A="$TMP/bundle-manifest-a"
OUT5B="$TMP/bundle-manifest-b"
OUT5C="$TMP/bundle-manifest-archive"
OUT5D="$TMP/bundle-manifest-saves"
mkdir -p "$REPO5/scripts" "$REPO5/playtest_sessions/$SESSION5/extra notes" \
	"$REPO5/logs" "$USER5/world_placement/slots" "$TMP/fakebin"
cp "$ROOT/scripts/collect_logs.sh" "$REPO5/scripts/collect_logs.sh"
printf '# report\n' > "$REPO5/playtest_sessions/$SESSION5/playtest_session.md"
printf 'godot log\n' > "$REPO5/playtest_sessions/$SESSION5/godot.log"
printf 'extra\n' > "$REPO5/playtest_sessions/$SESSION5/extra notes/notes \"#1\" café.md"
printf '[settings]\nversion=1\n' > "$USER5/settings.cfg"
printf '{"world":1}\n' > "$USER5/world_placement/world.json"
printf '{"slot":1}\n' > "$USER5/world_placement/slots/slot-1.json"
printf 'log line\n' > "$REPO5/logs/$WEIRD_LOG_NAME"
printf 'outside secret\n' > "$TMP/outside-secret.txt"
cat > "$TMP/fakebin/date" <<'SH'
#!/usr/bin/env bash
if [[ "$*" == *%Y%m%dT%H%M%SZ* ]]; then
	echo "20261220T000000Z"
else
	echo "2026-12-20T00:00:00Z"
fi
SH
chmod +x "$TMP/fakebin/date"
mkdir -p "$OUT5A"
ln -s "$TMP/outside-secret.txt" "$OUT5A/outside-link.txt"

PATH="$TMP/fakebin:$PATH" TOWNSMITH_USER_DIR="$USER5" \
	bash "$REPO5/scripts/collect_logs.sh" "$OUT5A" --no-archive \
	--log "$REPO5/logs/$WEIRD_LOG_NAME" >"$TMP/collect5a.out"
check test -f "$OUT5A/manifest.json"
check python3 "$TMP/validate_manifest.py" "$OUT5A" \
	"playtest_sessions/$SESSION5/playtest_session.md" \
	"playtest_sessions/$SESSION5/godot.log" \
	"playtest_sessions/$SESSION5/extra notes/notes \"#1\" café.md" \
	"settings.cfg" "environment.txt" "README.txt" "saves.txt" \
	"$WEIRD_LOG_NAME"
check test -L "$OUT5A/outside-link.txt"
check bash -c '! grep -q "outside-link" "$1"' _ "$OUT5A/manifest.json"
check bash -c '! grep -q "saves/" "$1"' _ "$OUT5A/manifest.json"
check bash -c '! grep -q "$1" "$2"' _ "$TMP" "$OUT5A/manifest.json"
check grep -q "^LOG_BUNDLE status=ok path=$OUT5A$" "$TMP/collect5a.out"

PATH="$TMP/fakebin:$PATH" TOWNSMITH_USER_DIR="$USER5" \
	bash "$REPO5/scripts/collect_logs.sh" "$OUT5B" --no-archive \
	--log "$REPO5/logs/$WEIRD_LOG_NAME" >"$TMP/collect5b.out"
check test -f "$OUT5B/manifest.json"
check cmp "$OUT5A/manifest.json" "$OUT5B/manifest.json"

PATH="$TMP/fakebin:$PATH" TOWNSMITH_USER_DIR="$USER5" \
	bash "$REPO5/scripts/collect_logs.sh" "$OUT5C" \
	--log "$REPO5/logs/$WEIRD_LOG_NAME" >"$TMP/collect5c.out"
check test -f "$OUT5C/manifest.json"
check test -f "$OUT5C.tar.gz"
check grep -q "^LOG_BUNDLE status=ok path=$OUT5C.tar.gz$" "$TMP/collect5c.out"
check bash -c 'tar -tzf "$1" | grep -qx "$2/manifest.json"' _ "$OUT5C.tar.gz" "$(basename "$OUT5C")"
check bash -c 'tar -xOzf "$1" "$2/manifest.json" | cmp - "$3"' _ \
	"$OUT5C.tar.gz" "$(basename "$OUT5C")" "$OUT5A/manifest.json"

PATH="$TMP/fakebin:$PATH" TOWNSMITH_USER_DIR="$USER5" \
	bash "$REPO5/scripts/collect_logs.sh" "$OUT5D" --no-archive --include-saves \
	--log "$REPO5/logs/$WEIRD_LOG_NAME" >"$TMP/collect5d.out"
check test -f "$OUT5D/manifest.json"
check test -f "$OUT5D/saves/world.json"
check python3 "$TMP/validate_manifest.py" "$OUT5D" \
	"saves/world.json" "saves/slots/slot-1.json" "PRIVACY.txt" "$WEIRD_LOG_NAME"

echo "REPO_TOOLING_SMOKE status=ok checks=$CHECKS"
