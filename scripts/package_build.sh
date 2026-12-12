#!/usr/bin/env bash
# Reproducible Godot export presets and packaging.
#
# Usage:
#   ./scripts/package_build.sh                 # structural check (default)
#   ./scripts/package_build.sh --check
#   ./scripts/package_build.sh --export all    # linux, windows, or all
#   ./scripts/package_build.sh --export linux
#   ./scripts/package_build.sh --dry-run       # version stamp only, no Godot
#
# Export templates are read from GODOT_EXPORT_TEMPLATES when set, otherwise
# from the Godot user data directory. A missing template set fails --export
# clearly and never leaves a partial build in the repo.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
MODE="check"
TARGET="all"
DRY_DIR=""

while [[ $# -gt 0 ]]; do
	case "$1" in
		--check) MODE="check"; shift ;;
		--dry-run)
			MODE="dryrun"
			shift
			if [[ $# -gt 0 && "$1" != -* ]]; then DRY_DIR="$1"; shift; fi
			;;
		--export)
			MODE="export"
			shift
			if [[ $# -gt 0 && "$1" != -* ]]; then TARGET="$1"; shift; fi
			;;
		linux|windows|all) TARGET="$1"; shift ;;
		--help|-h)
			sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			exit 0 ;;
		*) echo "Unknown argument: $1" >&2; exit 2 ;;
	esac
done

if [[ "$MODE" != "dryrun" ]] && ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# Resolve the build identity once: version, commit, dirty flag.
BUILD_VERSION="$(./scripts/version.sh | sed -n 's/.*version=\([^ ]*\).*/\1/p')"
BUILD_COMMIT="$(./scripts/version.sh | sed -n 's/.*commit=\([^ ]*\).*/\1/p')"
BUILD_DIRTY="$(./scripts/version.sh | sed -n 's/.*dirty=\([^ ]*\).*/\1/p')"

write_version_json() {
	local dir="$1"
	mkdir -p "$dir"
	printf '{\n  "version": "%s",\n  "commit": "%s",\n  "dirty": %s,\n  "built_unix": %s\n}\n' \
		"$BUILD_VERSION" "$BUILD_COMMIT" \
		"$([[ "$BUILD_DIRTY" == "1" ]] && echo true || echo false)" \
		"$(date -u +%s)" > "$dir/version.json"
	echo "PACKAGE_VERSION version=$BUILD_VERSION commit=$BUILD_COMMIT dirty=$BUILD_DIRTY path=$dir/version.json"
}

# A real export needs the GDExtension next to the project. Build the release
# library on demand; `--check` stays fast and never builds.
if [[ "$MODE" == "export" && ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" release >/dev/null
fi

PRESETS="$ROOT/godot/export_presets.cfg"
[[ -f "$PRESETS" ]] || { echo "Missing $PRESETS" >&2; exit 1; }

GODOT_VERSION="$("$GODOT_BIN" --version 2>/dev/null | head -1 || true)"
TEMPLATE_VERSION="$(cut -d. -f1-4 <<<"$GODOT_VERSION")"
TEMPLATE_ROOT="${GODOT_EXPORT_TEMPLATES:-${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates/$TEMPLATE_VERSION}"
TEMPLATES=no
if [[ -f "$TEMPLATE_ROOT/linux_release.x86_64" && -f "$TEMPLATE_ROOT/windows_release_x86_64.exe" ]]; then
	TEMPLATES=yes
fi

python3 - "$PRESETS" "$TEMPLATE_ROOT" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text()
blocks = re.split(r"^\[preset\.(\d+)\]\s*$", text, flags=re.M)
presets = {}
for i in range(1, len(blocks), 2):
    index = int(blocks[i])
    body = blocks[i + 1]
    values = dict(re.findall(r'^([A-Za-z0-9_/]+)="?([^"\n]*)"?$', body, flags=re.M))
    presets[index] = values

errors = []
if len(presets) != 2:
    errors.append(f"expected 2 presets, found {len(presets)}")
platforms = {presets[i].get("platform", "") for i in presets}
if platforms != {"Linux", "Windows Desktop"}:
    errors.append(f"unexpected platforms: {sorted(platforms)}")
for i, values in presets.items():
    name = values.get("name", f"preset {i}")
    if not values.get("export_path", "").startswith("build/"):
        errors.append(f"{name}: export_path must be under build/")
    options = values
    if options.get("binary_format/embed_pck") != "true":
        errors.append(f"{name}: embed_pck must be true")
    if options.get("custom_template/release", "") or options.get("custom_template/debug", ""):
        errors.append(f"{name}: custom templates must be empty for reproducibility")
    for key, value in values.items():
        if re.search(r"(secret|password|token|key)$", key, re.I) and value:
            errors.append(f"{name}: secret-looking option {key} must stay empty")
if errors:
    for error in errors:
        print(f"PACKAGE_BUILD status=error reason={error}", file=sys.stderr)
    raise SystemExit(1)
print("PACKAGE_BUILD_PRESETS status=ok presets=2 platforms=Linux,Windows")
PY

if [[ "$MODE" == "dryrun" ]]; then
	DRY_DIR="${DRY_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/townsmith-package.XXXXXX")}"
	write_version_json "$DRY_DIR/linux"
	write_version_json "$DRY_DIR/windows"
	echo "PACKAGE_BUILD status=ok presets=2 templates=$TEMPLATES mode=dryrun dir=$DRY_DIR"
	exit 0
fi

if [[ "$MODE" == "check" ]]; then
	echo "PACKAGE_BUILD status=ok presets=2 templates=$TEMPLATES mode=check"
	exit 0
fi

if [[ "$TEMPLATES" != "yes" ]]; then
	echo "PACKAGE_BUILD status=error reason=missing_templates path=$TEMPLATE_ROOT" >&2
	echo "Install Godot $TEMPLATE_VERSION export templates or set GODOT_EXPORT_TEMPLATES." >&2
	exit 1
fi

build_target() {
	local preset="$1" subdir="$2" output="$3"
	mkdir -p "$ROOT/build/$subdir"
	local abs="$ROOT/build/$subdir/$output"
	rm -f "$abs"
	echo "Exporting $preset -> $abs"
	"$GODOT_BIN" --headless --path "$ROOT/godot" --export-release "$preset" "$abs"
	if [[ ! -s "$abs" ]]; then
		echo "PACKAGE_BUILD status=error reason=empty_artifact preset=$preset" >&2
		exit 1
	fi
	stat -c 'PACKAGE_BUILD_ARTIFACT preset=%n bytes=%s' "$abs" 2>/dev/null || true
	write_version_json "$ROOT/build/$subdir"
}

case "$TARGET" in
	linux) build_target "Linux" "linux" "townsmith.x86_64" ;;
	windows) build_target "Windows Desktop" "windows" "townsmith.exe" ;;
	all)
		build_target "Linux" "linux" "townsmith.x86_64"
		build_target "Windows Desktop" "windows" "townsmith.exe"
		;;
	*) echo "Unknown target: $TARGET" >&2; exit 2 ;;
esac

echo "PACKAGE_BUILD status=ok presets=2 templates=yes mode=export target=$TARGET"
