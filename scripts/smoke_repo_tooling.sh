#!/usr/bin/env bash
# Regression self-test for the local repo tooling bug-hunt fixes:
# TOOL-01 run.sh recovery hint + docs, TOOL-02 CARGO_TARGET_DIR,
# TOOL-03 atomic GDExtension replacement, TOOL-04 collect_logs bundle layout.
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

echo "REPO_TOOLING_SMOKE status=ok checks=$CHECKS"
