#!/usr/bin/env bash
# Print the build identity of this checkout: version, short commit, dirty flag.
#
# Usage:
#   ./scripts/version.sh
#   # version=0.1.0 commit=a1d9a10 dirty=0
#
# The workspace version comes from Cargo.toml and the commit from git. No
# network access, no build, and no writes. Overrides replace detection for
# that field only:
#   TOWNSMITH_VERSION=1.2.3   TOWNSMITH_COMMIT=deadbee   TOWNSMITH_DIRTY=1
#
# `dirty=1` means `git status --porcelain` is non-empty (tracked edits or
# untracked files). Without a git checkout the commit is `unknown` and the
# tree is treated as clean.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

version_from_manifest() {
	awk '
		/^\[workspace\.package\]/ { section = 1; next }
		/^\[/ { section = 0 }
		section && /^version[[:space:]]*=/ {
			line = $0
			sub(/^[^=]*=[[:space:]]*"/, "", line)
			sub(/".*/, "", line)
			print line
			exit
		}
	' "$ROOT/Cargo.toml"
}

VERSION="${TOWNSMITH_VERSION:-}"
if [[ -z "$VERSION" ]]; then
	VERSION="$(version_from_manifest)"
fi
if [[ -z "$VERSION" ]]; then
	echo "version.sh: no [workspace.package] version in $ROOT/Cargo.toml" >&2
	exit 2
fi

COMMIT="${TOWNSMITH_COMMIT:-}"
if [[ -z "$COMMIT" ]]; then
	COMMIT="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || true)"
fi
if [[ -z "$COMMIT" ]]; then
	COMMIT="unknown"
fi

DIRTY="${TOWNSMITH_DIRTY:-}"
if [[ -z "$DIRTY" ]]; then
	if [[ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null || true)" ]]; then
		DIRTY=1
	else
		DIRTY=0
	fi
fi
if [[ "$DIRTY" != "0" && "$DIRTY" != "1" ]]; then
	echo "version.sh: dirty must be 0 or 1, got '$DIRTY'" >&2
	exit 2
fi

echo "version=$VERSION commit=$COMMIT dirty=$DIRTY"
