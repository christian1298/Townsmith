#!/usr/bin/env bash
# Build the Godot GDExtension library and copy it into godot/bin.
#
# Usage:
#   scripts/build_godot_ext.sh [debug|release] [--json]
#
# --json replaces the text markers with exactly one compact object on stdout:
#   {"status":"ok","profile":"debug","library":"godot/bin/libtownsmith_core.so","reused":false,"bytes":N,"sha256":"..."}
# `profile` is debug or release, `library` is repo-relative, and `reused` is
# true when TOWNSMITH_REUSE_EXT=1 skipped a fresh build. Failures print
#   {"status":"error","code":"...","message":"..."}
# on stdout when --json was requested and keep the non-zero exit code; a
# bounded diagnostic stays on stderr. Arguments are strict: duplicate flags or
# profiles, --json=VALUE, unknown flags, and extra positionals exit 2.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$ROOT/godot/bin/libtownsmith_core.so"
LIBRARY_REL="${DEST#"$ROOT"/}"

MODE="debug"
MODE_SET=0
JSON=0

# Bounded single-line text for stderr diagnostics and JSON messages.
bound_text() {
	local text="$1" limit="${2:-512}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	while [[ "$text" == *"  "* ]]; do text="${text//  / }"; done
	if (( ${#text} > limit )); then
		text="${text:0:limit-3}..."
	fi
	printf '%s' "$text"
}

# One bounded error object; stdout stays a single JSON line.
emit_error_json() {
	local code="$1" message="$2"
	BEXT_CODE="$code" BEXT_MESSAGE="$(bound_text "$message")" \
		python3 - <<'PY'
import json
import os

print(json.dumps({
    "status": "error",
    "code": os.environ["BEXT_CODE"],
    "message": os.environ["BEXT_MESSAGE"],
}, separators=(",", ":")))
PY
}

# One compact success object with a fixed key order and no absolute paths or
# timestamps: the library is repo-relative and the digest identifies the copy.
emit_success_json() {
	local profile="$1" reused="$2" bytes sha
	bytes="$(wc -c < "$DEST" | tr -d ' ')"
	sha="$(sha256sum "$DEST" | cut -d' ' -f1)"
	BEXT_PROFILE="$profile" BEXT_REUSED="$reused" BEXT_LIBRARY="$LIBRARY_REL" \
		BEXT_BYTES="$bytes" BEXT_SHA256="$sha" \
		python3 - <<'PY'
import json
import os

doc = {
    "status": "ok",
    "profile": os.environ["BEXT_PROFILE"],
    "library": os.environ["BEXT_LIBRARY"],
    "reused": os.environ["BEXT_REUSED"] == "1",
    "bytes": int(os.environ["BEXT_BYTES"]),
    "sha256": os.environ["BEXT_SHA256"],
}
print(json.dumps(doc, separators=(",", ":")))
PY
}

# Strict CLI failure: an error object when --json was requested, otherwise the
# historical silent stdout. Always exits 2.
cli_error() {
	local message="$1"
	if (( JSON_HINT )); then
		emit_error_json invalid_arguments "$message"
	fi
	printf 'build_godot_ext: %s\n' "$(bound_text "$message")" >&2
	exit 2
}

# A malformed --json still asks for a JSON error, so hint before parsing.
JSON_HINT=0
for arg in "$@"; do
	case "$arg" in
		--json | --json=*) JSON_HINT=1 ;;
	esac
done

while [[ $# -gt 0 ]]; do
	case "$1" in
		--json)
			(( JSON == 0 )) || cli_error "duplicate argument: --json"
			JSON=1
			shift
			;;
		--json=*)
			cli_error "invalid argument: $1"
			;;
		debug|release)
			(( MODE_SET == 0 )) || cli_error "unexpected positional argument: $1"
			MODE="$1"
			MODE_SET=1
			shift
			;;
		-*)
			cli_error "unknown argument: $1"
			;;
		*)
			cli_error "unexpected positional argument: $1"
			;;
	esac
done

# CI builds the debug extension once per job and sets TOWNSMITH_REUSE_EXT=1;
# smoke scripts call this helper repeatedly, so skip the cargo metadata/build
# round-trip while the copied library is still newer than every Rust source and
# Cargo manifest. Local builds (env unset) and release requested after a debug
# artifact keep their existing unconditional behavior.
if [[ "${TOWNSMITH_REUSE_EXT:-0}" == "1" && "$MODE" == "debug" && -f "$DEST" ]]; then
	if [[ -z "$(find "$ROOT/crates" "$ROOT/Cargo.toml" "$ROOT/Cargo.lock" -newer "$DEST" -print -quit 2>/dev/null)" ]]; then
		if (( JSON )); then
			emit_success_json debug 1
		fi
		exit 0
	fi
fi

if ! METADATA="$(cargo metadata --manifest-path "$ROOT/Cargo.toml" --no-deps --format-version 1)"; then
	if (( JSON )); then
		emit_error_json cargo_metadata "failed to resolve the Cargo target directory"
	fi
	echo "Failed to resolve the Cargo target directory." >&2
	exit 1
fi
if ! TARGET_DIR="$(python3 -c 'import json, sys; print(json.load(sys.stdin)["target_directory"])' <<<"$METADATA")"; then
	if (( JSON )); then
		emit_error_json cargo_metadata "invalid cargo metadata output"
	fi
	echo "Failed to parse the Cargo target directory." >&2
	exit 1
fi

build_extension() {
	if [[ "$MODE" == "release" ]]; then
		cargo build --manifest-path "$ROOT/Cargo.toml" --release -p godot_ext
	else
		cargo build --manifest-path "$ROOT/Cargo.toml" -p godot_ext
	fi
}

if [[ "$MODE" == "release" ]]; then
	SOURCE="$TARGET_DIR/release/libtownsmith_core.so"
else
	SOURCE="$TARGET_DIR/debug/libtownsmith_core.so"
fi

if (( JSON )); then
	# Keep stdout reserved for the single JSON object.
	if build_extension >&2; then :; else
		BUILD_RC=$?
		emit_error_json cargo_build "cargo build failed profile=$MODE exit=$BUILD_RC"
		exit "$BUILD_RC"
	fi
else
	build_extension
fi

if [[ ! -f "$SOURCE" ]]; then
	if (( JSON )); then
		emit_error_json build_artifact_missing "built GDExtension library not found profile=$MODE"
	fi
	echo "Built GDExtension library not found: $SOURCE" >&2
	exit 1
fi

mkdir -p "$ROOT/godot/bin"
TMP=""
cleanup() {
	if [[ -n "$TMP" ]]; then
		rm -f "$TMP"
	fi
}
trap cleanup EXIT
TMP="$(mktemp "$ROOT/godot/bin/.libtownsmith_core.so.XXXXXX")"
cp "$SOURCE" "$TMP"
chmod --reference="$SOURCE" "$TMP"
mv -f "$TMP" "$DEST"
TMP=""

if (( JSON )); then
	emit_success_json "$MODE" 0
	exit 0
fi

echo "Copied $SOURCE -> $DEST"
if [[ -x "$ROOT/scripts/version.sh" ]]; then
	read -r BUILD_VERSION BUILD_COMMIT BUILD_DIRTY <<<"$(./scripts/version.sh | sed -n 's/version=\([^ ]*\) commit=\([^ ]*\) dirty=\([^ ]*\)/\1 \2 \3/p')"
	echo "BUILD_INFO version=${BUILD_VERSION:-unknown} commit=${BUILD_COMMIT:-unknown} dirty=${BUILD_DIRTY:-0}"
fi
