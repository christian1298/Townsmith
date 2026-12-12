#!/usr/bin/env bash
# Reproducible package manifest smoke: two dry-runs agree and hashes verify.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

DIR_A="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-manifest-a.XXXXXX")"
DIR_B="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-manifest-b.XXXXXX")"
trap 'rm -rf "$DIR_A" "$DIR_B"' EXIT

marker() {
	local out="$1" count
	count="$(grep -c '^PACKAGE_MANIFEST ' <<<"$out" || true)"
	[[ "$count" == "1" ]] || {
		echo "PACKAGE_MANIFEST_SMOKE status=error reason=marker_count count=$count" >&2
		exit 1
	}
	grep '^PACKAGE_MANIFEST ' <<<"$out"
}

# Compare byte-for-byte with only the volatile built_unix value normalized.
compare_manifests() {
	local a="$1" b="$2"
	if ! diff -u <(sed -E 's/"built_unix": [0-9]+/"built_unix": 0/' "$a") \
		<(sed -E 's/"built_unix": [0-9]+/"built_unix": 0/' "$b") >/dev/null; then
		echo "PACKAGE_MANIFEST_SMOKE status=error reason=unstable_manifest" >&2
		exit 1
	fi
}

expected_license="$([[ -f LICENSE ]] && echo present || echo unset)"

OUT_A="$("$ROOT/scripts/package_build.sh" --dry-run "$DIR_A")"
OUT_B="$("$ROOT/scripts/package_build.sh" --dry-run "$DIR_B")"
MARK_A="$(marker "$OUT_A")"
MARK_B="$(marker "$OUT_B")"
[[ "$MARK_A" == *"target=dryrun"* && "$MARK_A" == *"license=$expected_license"* ]] || {
	echo "PACKAGE_MANIFEST_SMOKE status=error reason=marker got=$MARK_A" >&2
	exit 1
}
[[ "$MARK_A" == "$MARK_B" ]] || {
	echo "PACKAGE_MANIFEST_SMOKE status=error reason=marker_drift a=$MARK_A b=$MARK_B" >&2
	exit 1
}
compare_manifests "$DIR_A/linux/manifest.json" "$DIR_B/linux/manifest.json"
compare_manifests "$DIR_A/windows/manifest.json" "$DIR_B/windows/manifest.json"

# A dry-run has no exported artifact, so seed identical fixtures to exercise
# the bytes/sha256 path. Re-running the dry-run preserves them.
printf 'townsmith fixture linux\n' >"$DIR_A/linux/townsmith.x86_64"
printf 'townsmith fixture linux\n' >"$DIR_B/linux/townsmith.x86_64"
printf 'townsmith fixture windows\n' >"$DIR_A/windows/townsmith.exe"
printf 'townsmith fixture windows\n' >"$DIR_B/windows/townsmith.exe"
OUT_A="$("$ROOT/scripts/package_build.sh" --dry-run "$DIR_A")"
OUT_B="$("$ROOT/scripts/package_build.sh" --dry-run "$DIR_B")"
MARK_A="$(marker "$OUT_A")"
MARK_B="$(marker "$OUT_B")"
[[ "$MARK_A" == "$MARK_B" ]] || {
	echo "PACKAGE_MANIFEST_SMOKE status=error reason=marker_drift a=$MARK_A b=$MARK_B" >&2
	exit 1
}
compare_manifests "$DIR_A/linux/manifest.json" "$DIR_B/linux/manifest.json"
compare_manifests "$DIR_A/windows/manifest.json" "$DIR_B/windows/manifest.json"

python3 - "$DIR_A/linux/manifest.json" "$DIR_A/windows/manifest.json" <<'PY'
import hashlib
import json
import os
import sys

for path in sys.argv[1:]:
    data = json.load(open(path, encoding="utf-8"))
    names = [item["path"] for item in data["files"]]
    assert names == sorted(names), (path, names)
    assert names == ["townsmith.x86_64"] or names == ["townsmith.exe"], (path, names)
    for item in data["files"]:
        actual = open(os.path.join(os.path.dirname(path), item["path"]), "rb").read()
        assert item["bytes"] == len(actual), (path, item)
        assert item["sha256"] == hashlib.sha256(actual).hexdigest(), (path, item)
    assert data["target"] == "dryrun", (path, data)
    assert isinstance(data["built_unix"], int) and data["built_unix"] > 0, (path, data)
    assert (data["license"] == "unset") == (not os.path.isfile("LICENSE")), (path, data)
PY

echo "PACKAGE_MANIFEST_SMOKE status=ok stable=1 sorted=1 sha=1"
