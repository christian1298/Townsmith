#!/usr/bin/env bash
# Regression self-test for the local repo tooling bug-hunt fixes:
# TOOL-01 run.sh recovery hint + docs, TOOL-02 CARGO_TARGET_DIR,
# TOOL-03 atomic GDExtension replacement, TOOL-04 collect_logs bundle layout,
# TOOL-05 deterministic support-bundle manifest inventory and --json summary,
# TOOL-06 check.sh --list/--filter selection and strict argument handling.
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

# Validate the build_godot_ext.sh --json contract: one trailing-newline line,
# fixed key order, repo-relative library, and a digest that matches the copy.
cat > "$TMP/validate_ext_json.py" <<'PY'
import hashlib
import json
import sys

mode, path, dest = sys.argv[1], sys.argv[2], sys.argv[3]
raw = open(path, "rb").read()
if raw.count(b"\n") != 1 or not raw.endswith(b"\n"):
    raise SystemExit("expected exactly one trailing-newline-terminated line")
doc = json.loads(raw.decode("utf-8"))
if mode == "ok":
    profile, reused = sys.argv[4], sys.argv[5] == "1"
    if list(doc) != ["status", "profile", "library", "reused", "bytes", "sha256"]:
        raise SystemExit(f"unexpected key order: {list(doc)}")
    if doc["status"] != "ok" or doc["profile"] != profile or doc["reused"] is not reused:
        raise SystemExit(f"unexpected identity: {doc}")
    if doc["library"] != "godot/bin/libtownsmith_core.so":
        raise SystemExit(f"library is not repo-relative: {doc}")
    data = open(dest, "rb").read()
    if doc["bytes"] != len(data) or doc["sha256"] != hashlib.sha256(data).hexdigest():
        raise SystemExit(f"artifact digest mismatch: {doc}")
elif mode == "error":
    code = sys.argv[4]
    if list(doc) != ["status", "code", "message"]:
        raise SystemExit(f"unexpected key order: {list(doc)}")
    if doc["status"] != "error" or doc["code"] != code:
        raise SystemExit(f"unexpected error object: {doc}")
    if not doc["message"] or doc["message"].startswith("/") or "\n" in doc["message"]:
        raise SystemExit(f"unbounded or absolute message: {doc}")
else:
    raise SystemExit(f"unknown mode: {mode}")
PY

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
check test "$BUILD_OUT" = "Copied $TMP/external-target/debug/libtownsmith_core.so -> $DEST"
check test "$(cat "$DEST")" = "new-library-debug"
check test "$(stat -c %i "$DEST")" != "$OLD_INODE"
check test "$OLD_TEXT" = "old-library"

# --json: one compact object, no text marker, and no absolute checkout path.
(cd "$REPO2" && PATH="$BIN:$PATH" CARGO_TARGET_DIR="$TMP/external-target" \
	bash scripts/build_godot_ext.sh debug --json) > "$TMP/build.json"
check python3 "$TMP/validate_ext_json.py" ok "$TMP/build.json" "$DEST" debug 0
check bash -c '! grep -q "$1" "$2"' _ "$TMP" "$TMP/build.json"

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
(cd "$REPO3" && PATH="$ERROR_BIN:$PATH" TOWNSMITH_REUSE_EXT=1 \
	bash scripts/build_godot_ext.sh --json debug) > "$TMP/reuse.json" 2> "$TMP/reuse.err"
check test ! -s "$TMP/reuse.err"
check python3 "$TMP/validate_ext_json.py" ok "$TMP/reuse.json" "$REUSE_DEST" debug 1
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

# A missing artifact in --json mode keeps the exit code, prints one bounded
# error object, and leaves the existing destination intact.
set +e
(cd "$REPO2" && PATH="$BIN:$PATH" FAKE_NO_ARTIFACT=1 CARGO_TARGET_DIR="$TMP/missing-json-target" \
	bash scripts/build_godot_ext.sh --json debug) > "$TMP/missing.json" 2> "$TMP/missing.err"
MISSING_JSON_RC=$?
set -e
check test "$MISSING_JSON_RC" -eq 1
check test -s "$TMP/missing.err"
check test "$(wc -c < "$TMP/missing.err")" -le 1024
check python3 "$TMP/validate_ext_json.py" error "$TMP/missing.json" "$DEST" build_artifact_missing
check test "$(cat "$DEST")" = "new-library-release"

# Strict arguments: exit 2, bounded stderr, no build. A requested --json still
# prints one error object; otherwise stdout stays empty.
for ARGS in "--json --json" "--json=1" "--bogus" "debug release" "debug debug"; do
	set +e
	# shellcheck disable=SC2086
	(cd "$REPO2" && bash scripts/build_godot_ext.sh $ARGS) > "$TMP/args.json" 2> "$TMP/args.err"
	ARGS_RC=$?
	set -e
	check test "$ARGS_RC" -eq 2
	check test -s "$TMP/args.err"
	check test "$(wc -c < "$TMP/args.err")" -le 1024
	if [[ "$ARGS" == *--json* ]]; then
		check python3 "$TMP/validate_ext_json.py" error "$TMP/args.json" "$DEST" invalid_arguments
	else
		check test ! -s "$TMP/args.json"
	fi
done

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

# TOOL-05 JSON summary: compact deterministic success/error documents and
# strict CLI rejection. Without --json the LOG_BUNDLE marker is unchanged.
cat > "$TMP/validate_summary.py" <<'PY'
import hashlib
import json
import os
import sys

mode, raw_path = sys.argv[1], sys.argv[2]
raw = open(raw_path, "rb").read()
if raw.count(b"\n") != 1 or not raw.endswith(b"\n"):
    raise SystemExit("summary is not one trailing-newline-terminated line")
doc = json.loads(raw.decode("utf-8"))
expected_keys = {
    "archive", "bundle", "error", "file_bytes", "file_count",
    "include_saves", "manifest", "manifest_sha256", "output", "status",
}
if set(doc) != expected_keys:
    raise SystemExit(f"unexpected summary keys: {sorted(doc)}")
canonical = (
    json.dumps(doc, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    .encode("utf-8") + b"\n"
)
if raw != canonical:
    raise SystemExit("summary is not canonical compact sorted JSON")
if mode == "success":
    out, bundle, archive, saves = sys.argv[3:]
    if doc["status"] != "ok" or doc["error"] is not None:
        raise SystemExit(f"unexpected success status/error: {doc}")
    if doc["output"] != out:
        raise SystemExit(f"unexpected output: {doc}")
    if doc["bundle"] != bundle or doc["archive"] != (archive == "1"):
        raise SystemExit(f"unexpected bundle/archive: {doc}")
    if doc["include_saves"] != (saves == "1"):
        raise SystemExit(f"unexpected include_saves: {doc}")
    manifest_path = os.path.join(out, "manifest.json")
    if doc["manifest"] != manifest_path:
        raise SystemExit(f"unexpected manifest path: {doc}")
    manifest_raw = open(manifest_path, "rb").read()
    if doc["manifest_sha256"] != hashlib.sha256(manifest_raw).hexdigest():
        raise SystemExit("manifest_sha256 mismatch")
    manifest = json.loads(manifest_raw.decode("utf-8"))
    if doc["file_count"] != len(manifest["files"]):
        raise SystemExit("file_count mismatch")
    if doc["file_bytes"] != sum(entry["bytes"] for entry in manifest["files"]):
        raise SystemExit("file_bytes mismatch")
else:
    rc, stage, code = int(sys.argv[3]), sys.argv[4], sys.argv[5]
    if doc["status"] != "error" or rc == 0:
        raise SystemExit(f"unexpected error status/rc: {doc} rc={rc}")
    if doc["error"] != {"code": code, "exit": rc, "stage": stage}:
        raise SystemExit(f"unexpected error object: {doc}")
    for key in ("bundle", "manifest", "manifest_sha256", "file_count", "file_bytes"):
        if doc[key] is not None:
            raise SystemExit(f"expected {key}=null on error: {doc}")
    if not isinstance(doc["output"], str) or not doc["output"]:
        raise SystemExit(f"expected bounded output path on error: {doc}")
PY

# Default stdout stays exactly the legacy marker when --json is absent.
check test "$(cat "$TMP/collect5a.out")" = "LOG_BUNDLE status=ok path=$OUT5A"

# --no-archive --json: one compact success object; repeat is byte-identical.
OUT5J="$TMP/bundle-json"
PATH="$TMP/fakebin:$PATH" TOWNSMITH_USER_DIR="$USER5" \
	bash "$REPO5/scripts/collect_logs.sh" "$OUT5J" --no-archive --json \
	--log "$REPO5/logs/$WEIRD_LOG_NAME" >"$TMP/collect5j.out" 2>"$TMP/collect5j.err"
check test ! -s "$TMP/collect5j.err"
check test ! -e "$OUT5J.tar.gz"
check test ! -e "$OUT5J/saves"
check bash -c '! grep -q "^LOG_BUNDLE " "$1"' _ "$TMP/collect5j.out"
check python3 "$TMP/validate_summary.py" success "$TMP/collect5j.out" \
	"$OUT5J" "$OUT5J" 0 0
check python3 "$TMP/validate_manifest.py" "$OUT5J" \
	"environment.txt" "saves.txt" "README.txt" "$WEIRD_LOG_NAME"
PATH="$TMP/fakebin:$PATH" TOWNSMITH_USER_DIR="$USER5" \
	bash "$REPO5/scripts/collect_logs.sh" "$OUT5J" --no-archive --json \
	--log "$REPO5/logs/$WEIRD_LOG_NAME" >"$TMP/collect5j2.out"
check cmp "$TMP/collect5j.out" "$TMP/collect5j2.out"

# Default archive --json points at the tar.gz artifact and keeps manifest inside it.
OUT5K="$TMP/bundle-json-archive"
PATH="$TMP/fakebin:$PATH" TOWNSMITH_USER_DIR="$USER5" \
	bash "$REPO5/scripts/collect_logs.sh" "$OUT5K" --json \
	--log "$REPO5/logs/$WEIRD_LOG_NAME" >"$TMP/collect5k.out" 2>"$TMP/collect5k.err"
check test ! -s "$TMP/collect5k.err"
check test -f "$OUT5K.tar.gz"
check python3 "$TMP/validate_summary.py" success "$TMP/collect5k.out" \
	"$OUT5K" "$OUT5K.tar.gz" 1 0
check bash -c 'tar -xOzf "$1" "$2/manifest.json" | cmp - "$3"' _ \
	"$OUT5K.tar.gz" "$(basename "$OUT5K")" "$OUT5K/manifest.json"

# --include-saves --json reports the flag and counts the opt-in save files.
OUT5L="$TMP/bundle-json-saves"
PATH="$TMP/fakebin:$PATH" TOWNSMITH_USER_DIR="$USER5" \
	bash "$REPO5/scripts/collect_logs.sh" "$OUT5L" --no-archive --include-saves --json \
	--log "$REPO5/logs/$WEIRD_LOG_NAME" >"$TMP/collect5l.out" 2>"$TMP/collect5l.err"
check test ! -s "$TMP/collect5l.err"
check test -f "$OUT5L/saves/world.json"
check python3 "$TMP/validate_summary.py" success "$TMP/collect5l.out" \
	"$OUT5L" "$OUT5L" 0 1
check python3 "$TMP/validate_manifest.py" "$OUT5L" \
	"saves/world.json" "saves/slots/slot-1.json" "PRIVACY.txt" "$WEIRD_LOG_NAME"

# Collection error (output path is a file): bounded JSON on stdout, non-zero exit.
NULL_OUT="$TMP/file-not-a-directory"
printf 'not a directory\n' > "$NULL_OUT"
set +e
TOWNSMITH_USER_DIR="$USER5" bash "$REPO5/scripts/collect_logs.sh" "$NULL_OUT" --json \
	>"$TMP/collect5err.out" 2>"$TMP/collect5err.err"
ERR_RC=$?
set -e
check test "$ERR_RC" -ne 0
check test -s "$TMP/collect5err.err"
check python3 "$TMP/validate_summary.py" error "$TMP/collect5err.out" \
	"$ERR_RC" collect collection_failed
check test "$(wc -l < "$TMP/collect5err.out")" -eq 1
check test "$(wc -c < "$TMP/collect5err.out")" -lt 1024

# Manifest error (manifest.json is a directory): preserves status and stage.
OUT5MERR="$TMP/bundle-json-manifest-error"
mkdir -p "$OUT5MERR/manifest.json"
set +e
TOWNSMITH_USER_DIR="$USER5" bash "$REPO5/scripts/collect_logs.sh" "$OUT5MERR" 	--no-archive --json >"$TMP/collect5merr.out" 2>"$TMP/collect5merr.err"
MERR_RC=$?
set -e
check test "$MERR_RC" -ne 0
check python3 "$TMP/validate_summary.py" error "$TMP/collect5merr.out" \
	"$MERR_RC" manifest manifest_failed

# Archive error (destination tar.gz is a directory): preserves status and stage.
OUT5AERR="$TMP/bundle-json-archive-error"
mkdir -p "$OUT5AERR.tar.gz"
set +e
TOWNSMITH_USER_DIR="$USER5" bash "$REPO5/scripts/collect_logs.sh" "$OUT5AERR" 	--json >"$TMP/collect5aerr.out" 2>"$TMP/collect5aerr.err"
AERR_RC=$?
set -e
check test "$AERR_RC" -ne 0
check python3 "$TMP/validate_summary.py" error "$TMP/collect5aerr.out" \
	"$AERR_RC" archive archive_failed

# Strict CLI parsing: exit 2, empty stdout, and no output directory created.
CLI_OUT="$TMP/bundle-cli-should-not-exist"
for cli_case in 	"--json=1 $CLI_OUT" 	"--json $CLI_OUT --json" 	"--bogus $CLI_OUT" 	"$CLI_OUT $TMP/extra-positional"; do
	set +e
	# shellcheck disable=SC2086
	TOWNSMITH_USER_DIR="$USER5" bash "$REPO5/scripts/collect_logs.sh" $cli_case \
		>"$TMP/collect5cli.out" 2>"$TMP/collect5cli.err"
	CLI_RC=$?
	set -e
	check test "$CLI_RC" -eq 2
	check test ! -s "$TMP/collect5cli.out"
	check test -s "$TMP/collect5cli.err"
	check test ! -e "$CLI_OUT"
	check test ! -e "$TMP/extra-positional"
done

# TOOL-06: check.sh --list and --filter select steps without running the rest.
REPO6="$TMP/repo-check"
mkdir -p "$REPO6/scripts"
cp "$ROOT/scripts/check.sh" "$REPO6/scripts/check.sh"
cat > "$REPO6/scripts/check_locale.sh" <<'SH'
#!/usr/bin/env bash
echo "fixture locale"
SH
cat > "$REPO6/scripts/check_docs.py" <<'PY'
print("fixture docs")
PY
chmod +x "$REPO6/scripts/check_locale.sh"
CHECK="$REPO6/scripts/check.sh"

cat > "$TMP/validate_check_list.py" <<'PY'
import json
import sys

names = json.load(open(sys.argv[1]))
lines = open(sys.argv[2]).read().splitlines()
if not isinstance(names, list) or names != lines:
    raise SystemExit(f"list JSON does not match text list: {names!r} != {lines!r}")
if len(names) < 3 or names[0] != "locale" or names[-1] != "test":
    raise SystemExit(f"unexpected step list: {names!r}")
if len(set(names)) != len(names):
    raise SystemExit("duplicate step names")
PY

cat > "$TMP/validate_check_summary.py" <<'PY'
import json
import sys

path, total, selected = sys.argv[1], int(sys.argv[2]), sys.argv[3].split(",")
doc = json.load(open(path))
if list(doc) != ["status", "exit", "steps", "counts"]:
    raise SystemExit(f"unexpected key order: {list(doc)}")
if doc["status"] != "ok" or doc["exit"] != 0:
    raise SystemExit(f"unexpected status: {doc}")
steps = doc["steps"]
if len(steps) != total:
    raise SystemExit(f"expected {total} steps, got {len(steps)}")
for step in steps:
    if list(step) != ["name", "status", "exit"]:
        raise SystemExit(f"unexpected step keys: {step}")
    if step["name"] in selected:
        if step != {"name": step["name"], "status": "ok", "exit": 0}:
            raise SystemExit(f"selected step did not run: {step}")
    elif step["status"] != "skipped" or step["exit"] is not None:
        raise SystemExit(f"unselected step not skipped: {step}")
expected = {"steps": total, "passed": len(selected), "failed": 0,
            "skipped": total - len(selected)}
if doc["counts"] != expected:
    raise SystemExit(f"unexpected counts: {doc['counts']} != {expected}")
PY

cat > "$TMP/validate_check_error.py" <<'PY'
import json
import sys

doc = json.load(open(sys.argv[1]))
if list(doc) != ["status", "code", "message"]:
    raise SystemExit(f"unexpected key order: {list(doc)}")
if doc["status"] != "error" or doc["code"] != "invalid_arguments":
    raise SystemExit(f"unexpected error object: {doc}")
message = doc["message"]
if "\n" in message or len(message) > 1024:
    raise SystemExit("unbounded error message")
for needle in ("unknown step: bogus", "valid steps:", "locale", "test"):
    if needle not in message:
        raise SystemExit(f"missing {needle!r} in {message!r}")
PY

(cd "$REPO6" && bash "$CHECK" --list) > "$TMP/check-list.txt"
check test "$(head -n 1 "$TMP/check-list.txt")" = locale
check test "$(tail -n 1 "$TMP/check-list.txt")" = test
check bash -c '! grep -q fixture "$1"' _ "$TMP/check-list.txt"
(cd "$REPO6" && bash "$CHECK" --list --json) > "$TMP/check-list.json"
check python3 "$TMP/validate_check_list.py" "$TMP/check-list.json" "$TMP/check-list.txt"
(cd "$REPO6" && bash "$CHECK" --list --filter docs,locale) > "$TMP/check-list-filter.txt"
check test "$(cat "$TMP/check-list-filter.txt")" = $'locale\ndocs'

(cd "$REPO6" && bash "$CHECK" --filter docs,locale) > "$TMP/check-filter.txt" 2> "$TMP/check-filter.err"
check test ! -s "$TMP/check-filter.err"
check test "$(cat "$TMP/check-filter.txt")" = $'fixture locale\nfixture docs'
(cd "$REPO6" && bash "$CHECK" --filter locale,docs --json) \
	> "$TMP/check-filter.json" 2> "$TMP/check-filter-json.err"
check test ! -s "$TMP/check-filter-json.err"
check python3 "$TMP/validate_check_summary.py" "$TMP/check-filter.json" \
	"$(wc -l < "$TMP/check-list.txt")" locale,docs

for ARGS in "--filter" "--filter=locale" "--filter locale --filter docs" \
	"--filter locale,locale" "--filter locale,,docs" "--list --list" \
	"--list=1" "--filter bogus"; do
	set +e
	# shellcheck disable=SC2086
	(cd "$REPO6" && bash "$CHECK" $ARGS) > "$TMP/check-args.out" 2> "$TMP/check-args.err"
	ARGS_RC=$?
	set -e
	check test "$ARGS_RC" -eq 2
	check test -s "$TMP/check-args.err"
	check test "$(wc -c < "$TMP/check-args.err")" -le 1024
	check test ! -s "$TMP/check-args.out"
done

set +e
(cd "$REPO6" && bash "$CHECK" --json --filter bogus) \
	> "$TMP/check-unknown.json" 2> "$TMP/check-unknown.err"
UNKNOWN_RC=$?
set -e
check test "$UNKNOWN_RC" -eq 2
check test -s "$TMP/check-unknown.err"
check python3 "$TMP/validate_check_error.py" "$TMP/check-unknown.json"

echo "REPO_TOOLING_SMOKE status=ok checks=$CHECKS"
