#!/usr/bin/env bash
# Version/commit stamping smoke: script (text + JSON), server flag, and package dry-run agree.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-version.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
PKG_DIR="$TMP/pkg"
ERR_OUT="$TMP/err.out"
ERR_MSG="$TMP/err.msg"

fail() {
	echo "VERSION_SMOKE status=error reason=$1${2:+ $2}" >&2
	exit 1
}

LINE="$("$ROOT/scripts/version.sh")"
[[ "$LINE" =~ ^version=([^ ]+)\ commit=([^ ]+)\ dirty=([01])$ ]] || {
	fail script_format "line=$LINE"
}
VERSION="${BASH_REMATCH[1]}"
COMMIT="${BASH_REMATCH[2]}"
DIRTY="${BASH_REMATCH[3]}"
[[ -n "$VERSION" && -n "$COMMIT" && -n "$DIRTY" ]] || {
	fail script_parse "line=$LINE"
}

# Existing text output and overrides remain byte-for-byte compatible.
TEXT_OVERRIDE="$(TOWNSMITH_VERSION=9.9.9 TOWNSMITH_COMMIT=abc1234 TOWNSMITH_DIRTY=1 "$ROOT/scripts/version.sh")"
[[ "$TEXT_OVERRIDE" == "version=9.9.9 commit=abc1234 dirty=1" ]] || {
	fail text_override "got=$TEXT_OVERRIDE"
}

# JSON mode is compact, single-line, stable key order, and boolean dirty.
JSON_OVERRIDE="$(TOWNSMITH_VERSION=9.9.9 TOWNSMITH_COMMIT=abc1234 TOWNSMITH_DIRTY=1 "$ROOT/scripts/version.sh" --json)"
[[ "$JSON_OVERRIDE" == '{"version":"9.9.9","commit":"abc1234","dirty":true}' ]] || {
	fail json_override "got=$JSON_OVERRIDE"
}
JSON_CLEAN_OVERRIDE="$(TOWNSMITH_VERSION=9.9.9 TOWNSMITH_COMMIT=abc1234 TOWNSMITH_DIRTY=0 "$ROOT/scripts/version.sh" --json)"
[[ "$JSON_CLEAN_OVERRIDE" == '{"version":"9.9.9","commit":"abc1234","dirty":false}' ]] || {
	fail json_clean_override "got=$JSON_CLEAN_OVERRIDE"
}

# Invalid arguments exit 2 with no stdout output.
expect_exit_2() {
	local label="$1"
	shift
	local status=0
	set +e
	"$@" >"$ERR_OUT" 2>"$ERR_MSG"
	status=$?
	set -e
	[[ "$status" == "2" ]] || fail "${label}_exit" "got=$status"
	[[ ! -s "$ERR_OUT" ]] || fail "${label}_stdout" "out=$(cat "$ERR_OUT")"
	[[ -s "$ERR_MSG" ]] || fail "${label}_stderr" "empty"
}

expect_exit_2 unknown_arg "$ROOT/scripts/version.sh" --bogus
expect_exit_2 stray_positional "$ROOT/scripts/version.sh" extra
expect_exit_2 json_value "$ROOT/scripts/version.sh" --json=1
expect_exit_2 duplicate_json "$ROOT/scripts/version.sh" --json --json
expect_exit_2 invalid_dirty env TOWNSMITH_DIRTY=2 "$ROOT/scripts/version.sh"
expect_exit_2 invalid_dirty_json env TOWNSMITH_DIRTY=2 "$ROOT/scripts/version.sh" --json

# Temp git checkout: clean, untracked, tracked edit, and no-git fallback.
REPO="$TMP/repo"
mkdir -p "$REPO/scripts"
cp "$ROOT/scripts/version.sh" "$REPO/scripts/version.sh"
chmod +x "$REPO/scripts/version.sh"
cat >"$REPO/Cargo.toml" <<'EOF'
[workspace]
members = []

[workspace.package]
version = "0.1.0"
EOF
git -C "$REPO" init -q
git -C "$REPO" add Cargo.toml scripts/version.sh
git -C "$REPO" -c user.name=Townsmith -c user.email=townsmith@example.invalid commit -q -m init
TMP_COMMIT="$(git -C "$REPO" rev-parse --short HEAD)"
CLEAN_TEXT="$("$REPO/scripts/version.sh")"
[[ "$CLEAN_TEXT" == "version=0.1.0 commit=$TMP_COMMIT dirty=0" ]] || {
	fail repo_text_clean "got=$CLEAN_TEXT"
}
CLEAN_JSON="$("$REPO/scripts/version.sh" --json)"
[[ "$CLEAN_JSON" == "{\"version\":\"0.1.0\",\"commit\":\"$TMP_COMMIT\",\"dirty\":false}" ]] || {
	fail repo_json_clean "got=$CLEAN_JSON"
}

touch "$REPO/untracked.txt"
UNTRACKED_JSON="$("$REPO/scripts/version.sh" --json)"
[[ "$UNTRACKED_JSON" == "{\"version\":\"0.1.0\",\"commit\":\"$TMP_COMMIT\",\"dirty\":true}" ]] || {
	fail repo_json_untracked "got=$UNTRACKED_JSON"
}

rm "$REPO/untracked.txt"
printf '\n# tracked edit\n' >>"$REPO/Cargo.toml"
TRACKED_JSON="$("$REPO/scripts/version.sh" --json)"
[[ "$TRACKED_JSON" == "{\"version\":\"0.1.0\",\"commit\":\"$TMP_COMMIT\",\"dirty\":true}" ]] || {
	fail repo_json_tracked "got=$TRACKED_JSON"
}

NOGIT="$TMP/nogit"
mkdir -p "$NOGIT/scripts"
cp "$ROOT/scripts/version.sh" "$NOGIT/scripts/version.sh"
chmod +x "$NOGIT/scripts/version.sh"
cat >"$NOGIT/Cargo.toml" <<'EOF'
[workspace.package]
version = "0.1.0"
EOF
NOGIT_JSON="$(GIT_CEILING_DIRECTORIES="$TMP" "$NOGIT/scripts/version.sh" --json)"
[[ "$NOGIT_JSON" == '{"version":"0.1.0","commit":"unknown","dirty":false}' ]] || {
	fail nogit_json "got=$NOGIT_JSON"
}

SERVER="$(cargo run -q -p townsmith-server -- --version 2>/dev/null | tail -1)"
[[ "$SERVER" =~ ^SERVER_VERSION\ version=([^ ]+)\ commit=([^ ]+)\ dirty=([01])\ status=ok$ ]] || {
	fail server_marker "got=${SERVER:-none}"
}
[[ "${BASH_REMATCH[1]}" == "$VERSION" && "${BASH_REMATCH[2]}" == "$COMMIT" ]] || {
	fail server_mismatch "version=${BASH_REMATCH[1]} commit=${BASH_REMATCH[2]}"
}

PKG="$("$ROOT/scripts/package_build.sh" --dry-run "$PKG_DIR" | grep '^PACKAGE_VERSION ' | head -1)"
[[ -n "$PKG" ]] || fail package_marker
python3 - "$PKG_DIR/linux/version.json" "$PKG_DIR/windows/version.json" "$VERSION" "$COMMIT" <<'PY'
import json, sys
want_version, want_commit = sys.argv[3], sys.argv[4]
for path in sys.argv[1:3]:
    data = json.load(open(path))
    assert data["version"] == want_version, (path, data)
    assert data["commit"] == want_commit, (path, data)
    assert isinstance(data["dirty"], bool), (path, data)
    assert isinstance(data["built_unix"], int) and data["built_unix"] > 0, (path, data)
PY

# Overrides win over detection, and an invalid dirty override is rejected.
OVERRIDE="$(TOWNSMITH_VERSION=9.9.9 TOWNSMITH_COMMIT=abc1234 TOWNSMITH_DIRTY=1 cargo run -q -p townsmith-server -- --version 2>/dev/null | tail -1)"
[[ "$OVERRIDE" == "SERVER_VERSION version=9.9.9 commit=abc1234 dirty=1 status=ok" ]] || {
	fail override "got=$OVERRIDE"
}

echo "VERSION_SMOKE status=ok version=$VERSION commit=$COMMIT dirty=$DIRTY"
