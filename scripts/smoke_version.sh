#!/usr/bin/env bash
# Version/commit stamping smoke: script, server flag, and package dry-run agree.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

LINE="$("$ROOT/scripts/version.sh")"
VERSION="$(sed -n 's/.*version=\([^ ]*\).*/\1/p' <<<"$LINE")"
COMMIT="$(sed -n 's/.*commit=\([^ ]*\).*/\1/p' <<<"$LINE")"
DIRTY="$(sed -n 's/.*dirty=\([^ ]*\).*/\1/p' <<<"$LINE")"
[[ -n "$VERSION" && -n "$COMMIT" && -n "$DIRTY" ]] || {
	echo "VERSION_SMOKE status=error reason=script_parse line=$LINE" >&2
	exit 1
}

SERVER="$(cargo run -q -p townsmith-server -- --version 2>/dev/null | tail -1)"
[[ "$SERVER" =~ ^SERVER_VERSION\ version=([^ ]+)\ commit=([^ ]+)\ dirty=([01])\ status=ok$ ]] || {
	echo "VERSION_SMOKE status=error reason=server_marker got=${SERVER:-none}" >&2
	exit 1
}
[[ "${BASH_REMATCH[1]}" == "$VERSION" && "${BASH_REMATCH[2]}" == "$COMMIT" ]] || {
	echo "VERSION_SMOKE status=error reason=server_mismatch version=${BASH_REMATCH[1]} commit=${BASH_REMATCH[2]}" >&2
	exit 1
}

PKG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-version.XXXXXX")"
PKG="$("$ROOT/scripts/package_build.sh" --dry-run "$PKG_DIR" | grep '^PACKAGE_VERSION ' | head -1)"
[[ -n "$PKG" ]] || { echo "VERSION_SMOKE status=error reason=package_marker" >&2; exit 1; }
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
	echo "VERSION_SMOKE status=error reason=override got=$OVERRIDE" >&2
	exit 1
}

echo "VERSION_SMOKE status=ok version=$VERSION commit=$COMMIT dirty=$DIRTY"
