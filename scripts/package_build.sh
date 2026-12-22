#!/usr/bin/env bash
# Reproducible Godot export presets and packaging.
#
# Usage:
#   ./scripts/package_build.sh                 # structural check (default)
#   ./scripts/package_build.sh --check
#   ./scripts/package_build.sh --export all    # linux, windows, or all
#   ./scripts/package_build.sh --export linux
#   ./scripts/package_build.sh --dry-run       # version stamp only, no Godot
#   ./scripts/package_build.sh --json ...      # one compact JSON summary
#   ./scripts/package_build.sh --self-test     # deterministic JSON fixture test
#
# Export templates are read from GODOT_EXPORT_TEMPLATES when set, otherwise
# from the Godot user data directory. A missing template set fails --export
# clearly and never leaves a partial build in the repo.
#
# --json contract (one compact object on stdout, no timestamps or absolute
# paths):
#   {"status":"ok","package":"townsmith","version":"...","commit":"...",
#    "dirty":false,"mode":"check|dryrun|export","target":"...","presets":2,
#    "templates":"yes|no","godot_version":"...","artifacts":["build/..."],
#    "file_count":N,"total_bytes":N,"checksum":"sha256:..."|null}
#   artifacts are sorted repo-relative exported binaries. file_count,
#   total_bytes, and checksum aggregate the deterministic manifest.json
#   entries (version.json and manifest.json are excluded): checksum is the
#   single file sha256, else sha256 over the sorted
#   "<target>/<path>:<sha256>" lines, else null. Failures print
#   {"status":"error","code":"...","message":"..."} on stdout and keep the
#   same non-zero exit code and side effects as text mode.
#   Arguments are strict: duplicate flags/targets, --json=VALUE, unknown
#   flags, and extra positionals exit 2 with a bounded stderr message.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
MODE="check"
TARGET="all"
DRY_DIR=""
JSON=0
SELF_TEST=0
MODE_SET=0
TARGET_SET=0
DRY_DIR_SET=0
ARTIFACTS=()
MANIFESTS=()

bound_message() {
	local text="$1" limit="${2:-512}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	while [[ "$text" == *"  "* ]]; do text="${text//  / }"; done
	if (( ${#text} > limit )); then
		printf '%s...' "${text:0:limit-3}"
	else
		printf '%s' "$text"
	fi
}

usage_error() {
	echo "package_build: $(bound_message "$1")" >&2
	exit 2
}

emit_error_json() {
	local code="$1" message="$2" rc="${3:-1}"
	PB_CODE="$(bound_message "$code" 64)" \
		PB_MESSAGE="$(bound_message "$message")" \
		python3 - <<'PY'
import json
import os

print(json.dumps({
    "status": "error",
    "code": os.environ["PB_CODE"],
    "message": os.environ["PB_MESSAGE"],
}, separators=(",", ":")))
PY
	exit "$rc"
}

package_build_usage() {
	awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "${BASH_SOURCE[0]}"
}

# Deterministic fixture test: a temp fake checkout with a stub Godot and a
# stub version source exercises the JSON success, error, and strict-argument
# paths. It never touches this checkout's build output.
run_self_test() {
	local tmp fixture stub templates cases=0 rc=0 out="" err="" expected sha bytes agg
	local bad RUN_TEMPLATES=""
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-package-selftest.XXXXXX")"
	SELFTEST_TMP_DIR="$tmp"
	trap 'rm -rf "$SELFTEST_TMP_DIR"' EXIT

	selftest_fail() {
		echo "PACKAGE_BUILD_JSON_SELFTEST status=error reason=$1${2:+ detail=$2}" >&2
		exit 1
	}
	pass() { cases=$((cases + 1)); }

	fixture="$tmp/repo"
	stub="$tmp/bin/godot"
	templates="$tmp/templates"
	mkdir -p "$fixture/scripts" "$fixture/godot/bin" "$tmp/bin" \
		"$templates" "$tmp/empty-templates"
	cp "${BASH_SOURCE[0]}" "$fixture/scripts/package_build.sh"
	chmod +x "$fixture/scripts/package_build.sh"
	cat >"$fixture/scripts/version.sh" <<'SH'
#!/usr/bin/env bash
echo "version=9.9.9 commit=abc1234 dirty=0"
SH
	chmod +x "$fixture/scripts/version.sh"
	: >"$fixture/godot/bin/libtownsmith_core.so"
	: >"$templates/linux_release.x86_64"
	: >"$templates/windows_release_x86_64.exe"
	cat >"$fixture/godot/export_presets.cfg" <<'CFG'
[preset.0]
name="Linux"
platform="Linux"
export_path="build/linux/townsmith.x86_64"
binary_format/embed_pck=true
custom_template/release=""
custom_template/debug=""

[preset.1]
name="Windows Desktop"
platform="Windows Desktop"
export_path="build/windows/townsmith.exe"
binary_format/embed_pck=true
custom_template/release=""
custom_template/debug=""
CFG
	cat >"$stub" <<'SH'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then
	echo "4.7.1.stable"
	exit 0
fi
out="${!#}"
if [[ -n "${STUB_GODOT_FAIL_EXPORT:-}" ]]; then
	echo "stub godot: export failed" >&2
	exit 7
fi
mkdir -p "$(dirname "$out")"
if [[ -n "${STUB_GODOT_EMPTY:-}" ]]; then
	: >"$out"
else
	printf 'townsmith-selftest-artifact\n' >"$out"
fi
SH
	chmod +x "$stub"

	fixture_run() {
		rc=0
		(
			cd "$fixture"
			GODOT="$stub" \
				GODOT_EXPORT_TEMPLATES="${RUN_TEMPLATES:-$templates}" \
				STUB_GODOT_FAIL_EXPORT="${STUB_GODOT_FAIL_EXPORT:-}" \
				STUB_GODOT_EMPTY="${STUB_GODOT_EMPTY:-}" \
				./scripts/package_build.sh "$@"
		) >"$tmp/out" 2>"$tmp/err" || rc=$?
		out="$(cat "$tmp/out")"
		err="$(cat "$tmp/err")"
	}

	# Text output is unchanged.
	fixture_run --check
	expected="$(printf 'PACKAGE_BUILD_PRESETS status=ok presets=2 platforms=Linux,Windows\nPACKAGE_BUILD status=ok presets=2 templates=yes mode=check')"
	[[ "$rc" -eq 0 ]] || selftest_fail check_text_exit "got=$rc err=$err"
	[[ "$out" == "$expected" ]] || selftest_fail check_text_stdout "got=$out"
	pass

	# JSON check: one compact line, fixed key order, no paths or timestamps.
	fixture_run --check --json
	expected='{"status":"ok","package":"townsmith","version":"9.9.9","commit":"abc1234","dirty":false,"mode":"check","target":"all","presets":2,"templates":"yes","godot_version":"4.7.1.stable","artifacts":[],"file_count":0,"total_bytes":0,"checksum":null}'
	[[ "$rc" -eq 0 ]] || selftest_fail check_json_exit "got=$rc err=$err"
	[[ "$out" == "$expected" ]] || selftest_fail check_json_stdout "got=$out"
	[[ "$(wc -l <<<"$out" | tr -d ' ')" == "1" ]] || selftest_fail check_json_lines
	pass

	# Text dry-run keeps its exact four summary lines.
	fixture_run --dry-run "$tmp/dryrun-text"
	expected="$(printf 'PACKAGE_BUILD_PRESETS status=ok presets=2 platforms=Linux,Windows\nPACKAGE_VERSION version=9.9.9 commit=abc1234 dirty=0 path=%s/linux/version.json\nPACKAGE_VERSION version=9.9.9 commit=abc1234 dirty=0 path=%s/windows/version.json\nPACKAGE_MANIFEST status=ok version=9.9.9 commit=abc1234 target=dryrun files=0 license=unset\nPACKAGE_BUILD status=ok presets=2 templates=yes mode=dryrun dir=%s' \
		"$tmp/dryrun-text" "$tmp/dryrun-text" "$tmp/dryrun-text")"
	[[ "$rc" -eq 0 && "$out" == "$expected" ]] || selftest_fail dryrun_text "rc=$rc got=$out"
	pass

	# JSON dry-run aggregates a seeded fixture through manifest.json.
	mkdir -p "$tmp/dryrun-json/linux"
	printf 'townsmith fixture linux\n' >"$tmp/dryrun-json/linux/townsmith.x86_64"
	sha="$(printf 'townsmith fixture linux\n' | sha256sum | cut -d' ' -f1)"
	bytes="$(printf 'townsmith fixture linux\n' | wc -c | tr -d ' ')"
	fixture_run --dry-run "$tmp/dryrun-json" --json
	expected="{\"status\":\"ok\",\"package\":\"townsmith\",\"version\":\"9.9.9\",\"commit\":\"abc1234\",\"dirty\":false,\"mode\":\"dryrun\",\"target\":\"dryrun\",\"presets\":2,\"templates\":\"yes\",\"godot_version\":\"4.7.1.stable\",\"artifacts\":[],\"file_count\":1,\"total_bytes\":$bytes,\"checksum\":\"sha256:$sha\"}"
	[[ "$rc" -eq 0 && "$out" == "$expected" ]] || selftest_fail dryrun_json "rc=$rc got=$out"
	pass

	# JSON export: repo-relative artifact, byte count, and manifest sha256.
	sha="$(printf 'townsmith-selftest-artifact\n' | sha256sum | cut -d' ' -f1)"
	bytes="$(printf 'townsmith-selftest-artifact\n' | wc -c | tr -d ' ')"
	fixture_run --export linux --json
	expected="{\"status\":\"ok\",\"package\":\"townsmith\",\"version\":\"9.9.9\",\"commit\":\"abc1234\",\"dirty\":false,\"mode\":\"export\",\"target\":\"linux\",\"presets\":2,\"templates\":\"yes\",\"godot_version\":\"4.7.1.stable\",\"artifacts\":[\"build/linux/townsmith.x86_64\"],\"file_count\":1,\"total_bytes\":$bytes,\"checksum\":\"sha256:$sha\"}"
	[[ "$rc" -eq 0 && "$out" == "$expected" ]] || selftest_fail export_json "rc=$rc got=$out"
	[[ -f "$fixture/build/linux/townsmith.x86_64" ]] || selftest_fail export_artifact_missing
	pass

	# Two targets: both artifacts and the aggregate manifest checksum.
	fixture_run --export all --json
	agg="$(printf 'linux/townsmith.x86_64:%s\nwindows/townsmith.exe:%s\n' "$sha" "$sha" | sha256sum | cut -d' ' -f1)"
	expected="{\"status\":\"ok\",\"package\":\"townsmith\",\"version\":\"9.9.9\",\"commit\":\"abc1234\",\"dirty\":false,\"mode\":\"export\",\"target\":\"all\",\"presets\":2,\"templates\":\"yes\",\"godot_version\":\"4.7.1.stable\",\"artifacts\":[\"build/linux/townsmith.x86_64\",\"build/windows/townsmith.exe\"],\"file_count\":2,\"total_bytes\":$((bytes * 2)),\"checksum\":\"sha256:$agg\"}"
	[[ "$rc" -eq 0 && "$out" == "$expected" ]] || selftest_fail export_all_json "rc=$rc got=$out"
	pass

	# Missing input: error JSON, exit 1, no stderr noise.
	mv "$fixture/godot/export_presets.cfg" "$tmp/export_presets.cfg"
	fixture_run --check --json
	[[ "$rc" -eq 1 ]] || selftest_fail missing_presets_exit "got=$rc"
	[[ "$out" == '{"status":"error","code":"missing_presets","message":"missing godot/export_presets.cfg"}' ]] || \
		selftest_fail missing_presets_json "got=$out"
	[[ -z "$err" ]] || selftest_fail missing_presets_stderr "got=$err"
	mv "$tmp/export_presets.cfg" "$fixture/godot/export_presets.cfg"
	pass

	# Failing export keeps Godot's exit code and reports a stable code.
	STUB_GODOT_FAIL_EXPORT=1 fixture_run --export linux --json
	STUB_GODOT_FAIL_EXPORT=""
	[[ "$rc" -eq 7 ]] || selftest_fail export_failed_exit "got=$rc"
	[[ "$out" == '{"status":"error","code":"export_failed","message":"godot export failed preset=Linux exit=7"}' ]] || \
		selftest_fail export_failed_json "got=$out"
	pass

	# Empty artifact.
	STUB_GODOT_EMPTY=1 fixture_run --export linux --json
	STUB_GODOT_EMPTY=""
	[[ "$rc" -eq 1 ]] || selftest_fail empty_artifact_exit "got=$rc"
	[[ "$out" == '{"status":"error","code":"empty_artifact","message":"godot produced an empty artifact preset=Linux"}' ]] || \
		selftest_fail empty_artifact_json "got=$out"
	pass

	# Missing export templates.
	RUN_TEMPLATES="$tmp/empty-templates" fixture_run --export linux --json
	RUN_TEMPLATES=""
	[[ "$rc" -eq 1 ]] || selftest_fail missing_templates_exit "got=$rc"
	[[ "$out" == '{"status":"error","code":"missing_templates","message":"missing Godot 4.7.1.stable export templates (set GODOT_EXPORT_TEMPLATES)"}' ]] || \
		selftest_fail missing_templates_json "got=$out"
	pass

	# Strict arguments: exit 2, empty stdout, bounded stderr.
	for bad in "--json --json" "--json=1" "--bogus" "--check --check" "linux windows"; do
		# shellcheck disable=SC2086
		fixture_run $bad
		[[ "$rc" -eq 2 ]] || selftest_fail strict_exit "args=$bad got=$rc"
		[[ -z "$out" ]] || selftest_fail strict_stdout "args=$bad got=$out"
		[[ -n "$err" ]] || selftest_fail strict_stderr "args=$bad empty"
		[[ "${#err}" -le 600 ]] || selftest_fail strict_stderr_long "args=$bad len=${#err}"
	done
	pass

	echo "PACKAGE_BUILD_JSON_SELFTEST cases=$cases status=ok"
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--check)
			[[ "$MODE_SET" -eq 0 ]] || usage_error "duplicate mode argument: $1"
			MODE="check"; MODE_SET=1; shift ;;
		--dry-run)
			[[ "$MODE_SET" -eq 0 ]] || usage_error "duplicate mode argument: $1"
			MODE="dryrun"; MODE_SET=1; shift
			if [[ $# -gt 0 && "$1" != -* ]]; then
				DRY_DIR="$1"; DRY_DIR_SET=1; shift
			fi
			;;
		--export)
			[[ "$MODE_SET" -eq 0 ]] || usage_error "duplicate mode argument: $1"
			MODE="export"; MODE_SET=1; shift
			if [[ $# -gt 0 && "$1" != -* ]]; then
				[[ "$TARGET_SET" -eq 0 ]] || usage_error "duplicate target: $1"
				TARGET="$1"; TARGET_SET=1; shift
			fi
			;;
		linux|windows|all)
			[[ "$TARGET_SET" -eq 0 ]] || usage_error "duplicate target: $1"
			TARGET="$1"; TARGET_SET=1; shift ;;
		--json)
			[[ "$JSON" -eq 0 ]] || usage_error "duplicate argument: --json"
			JSON=1; shift ;;
		--json=*)
			usage_error "--json does not take a value: $1" ;;
		--self-test)
			[[ "$SELF_TEST" -eq 0 ]] || usage_error "duplicate argument: --self-test"
			SELF_TEST=1; shift ;;
		--help|-h)
			package_build_usage
			exit 0 ;;
		*)
			usage_error "unknown argument: $1" ;;
	esac
done

if [[ "$SELF_TEST" -eq 1 ]]; then
	[[ "$MODE_SET" -eq 0 && "$TARGET_SET" -eq 0 && "$DRY_DIR_SET" -eq 0 && "$JSON" -eq 0 ]] \
		|| usage_error "--self-test cannot be combined with other arguments"
	run_self_test
	exit 0
fi

if [[ "$MODE" != "dryrun" ]] && ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	if [[ "$JSON" -eq 1 ]]; then
		emit_error_json godot_not_found "godot not found; set GODOT" 2
	fi
	echo "Godot not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi

# Resolve the build identity once: version, commit, dirty flag.
BUILD_VERSION="$(./scripts/version.sh | sed -n 's/.*version=\([^ ]*\).*/\1/p')"
BUILD_COMMIT="$(./scripts/version.sh | sed -n 's/.*commit=\([^ ]*\).*/\1/p')"
BUILD_DIRTY="$(./scripts/version.sh | sed -n 's/.*dirty=\([^ ]*\).*/\1/p')"
BUILD_UNIX="$(date -u +%s)"

LICENSE_FILE="$ROOT/LICENSE"
if [[ -f "$LICENSE_FILE" ]]; then LICENSE_STATE=present; else LICENSE_STATE=unset; fi

write_version_json() {
	local dir="$1"
	mkdir -p "$dir"
	printf '{\n  "version": "%s",\n  "commit": "%s",\n  "dirty": %s,\n  "built_unix": %s\n}\n' \
		"$BUILD_VERSION" "$BUILD_COMMIT" \
		"$([[ "$BUILD_DIRTY" == "1" ]] && echo true || echo false)" \
		"$BUILD_UNIX" > "$dir/version.json"
	if [[ "$JSON" -eq 0 ]]; then
		echo "PACKAGE_VERSION version=$BUILD_VERSION commit=$BUILD_COMMIT dirty=$BUILD_DIRTY path=$dir/version.json"
	fi
}

# Write a deterministic manifest beside version.json. The volatile
# version.json/manifest.json are excluded so repeated builds hash the shipped
# artifacts, not the timestamp. Sets MANIFEST_FILES to the listed file count.
write_manifest() {
	local dir="$1" target="$2"
	mkdir -p "$dir"
	MANIFEST_FILES="$(PKG_DIR="$dir" PKG_TARGET="$target" \
		PKG_VERSION="$BUILD_VERSION" PKG_COMMIT="$BUILD_COMMIT" \
		PKG_DIRTY="$BUILD_DIRTY" PKG_UNIX="$BUILD_UNIX" \
		PKG_GODOT="$GODOT_VERSION" PKG_LICENSE_FILE="$LICENSE_FILE" \
		python3 - <<'PY'
import hashlib
import json
import os
from pathlib import Path

root = Path(os.environ["PKG_DIR"])
license_file = Path(os.environ["PKG_LICENSE_FILE"])
license_value = "unset"
if license_file.is_file():
    license_value = license_file.read_text(encoding="utf-8", errors="replace").strip()

# version.json carries built_unix and manifest.json cannot hash itself.
excluded = {"version.json", "manifest.json"}
files = []
for entry in sorted(root.iterdir(), key=lambda p: p.name):
    if entry.name in excluded or not entry.is_file() or entry.is_symlink():
        continue
    data = entry.read_bytes()
    files.append({
        "path": entry.name,
        "bytes": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
    })
files.sort(key=lambda item: item["path"])

manifest = {
    "version": os.environ["PKG_VERSION"],
    "commit": os.environ["PKG_COMMIT"],
    "dirty": os.environ["PKG_DIRTY"] == "1",
    "built_unix": int(os.environ["PKG_UNIX"]),
    "target": os.environ["PKG_TARGET"],
    "godot_version": os.environ["PKG_GODOT"],
    "files": files,
    "license": license_value,
}
(root / "manifest.json").write_text(
    json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
)
print(len(files))
PY
)"
}

# One compact summary built from the same version identity and the manifests
# written above. No timestamps, no absolute paths.
emit_success_json() {
	local mode="$1" target="$2"
	PB_MODE="$mode" PB_TARGET="$target" \
		PB_TEMPLATES="$TEMPLATES" PB_GODOT_VERSION="$GODOT_VERSION" \
		PB_VERSION="$BUILD_VERSION" PB_COMMIT="$BUILD_COMMIT" PB_DIRTY="$BUILD_DIRTY" \
		PB_ARTIFACTS="$(printf '%s\n' "${ARTIFACTS[@]+"${ARTIFACTS[@]}"}")" \
		PB_MANIFESTS="$(printf '%s\n' "${MANIFESTS[@]+"${MANIFESTS[@]}"}")" \
		python3 - <<'PY'
import hashlib
import json
import os
from pathlib import Path


def lines(name):
    return [line for line in os.environ.get(name, "").splitlines() if line]


entries = []
file_count = 0
total_bytes = 0
for manifest_path in lines("PB_MANIFESTS"):
    manifest = json.loads(Path(manifest_path).read_text(encoding="utf-8"))
    target_dir = Path(manifest_path).parent.name
    for item in manifest["files"]:
        entries.append(f"{target_dir}/{item['path']}:{item['sha256']}")
        file_count += 1
        total_bytes += int(item["bytes"])
entries.sort()
if not entries:
    checksum = None
elif len(entries) == 1:
    checksum = "sha256:" + entries[0].rsplit(":", 1)[1]
else:
    checksum = "sha256:" + hashlib.sha256(
        ("\n".join(entries) + "\n").encode("utf-8")
    ).hexdigest()

doc = {
    "status": "ok",
    "package": "townsmith",
    "version": os.environ["PB_VERSION"],
    "commit": os.environ["PB_COMMIT"],
    "dirty": os.environ["PB_DIRTY"] == "1",
    "mode": os.environ["PB_MODE"],
    "target": os.environ["PB_TARGET"],
    "presets": 2,
    "templates": os.environ["PB_TEMPLATES"],
    "godot_version": os.environ["PB_GODOT_VERSION"],
    "artifacts": sorted(lines("PB_ARTIFACTS")),
    "file_count": file_count,
    "total_bytes": total_bytes,
    "checksum": checksum,
}
print(json.dumps(doc, separators=(",", ":")))
PY
}

# A real export needs the GDExtension next to the project. Build the release
# library on demand; `--check` stays fast and never builds.
if [[ "$MODE" == "export" && ! -f "$ROOT/godot/bin/libtownsmith_core.so" ]]; then
	"$ROOT/scripts/build_godot_ext.sh" release >/dev/null
fi

PRESETS="$ROOT/godot/export_presets.cfg"
if [[ ! -f "$PRESETS" ]]; then
	if [[ "$JSON" -eq 1 ]]; then
		emit_error_json missing_presets "missing godot/export_presets.cfg" 1
	fi
	echo "Missing $PRESETS" >&2
	exit 1
fi

GODOT_VERSION="$("$GODOT_BIN" --version 2>/dev/null | head -1 || true)"
TEMPLATE_VERSION="$(cut -d. -f1-4 <<<"$GODOT_VERSION")"
TEMPLATE_ROOT="${GODOT_EXPORT_TEMPLATES:-${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates/$TEMPLATE_VERSION}"
TEMPLATES=no
if [[ -f "$TEMPLATE_ROOT/linux_release.x86_64" && -f "$TEMPLATE_ROOT/windows_release_x86_64.exe" ]]; then
	TEMPLATES=yes
fi

validate_presets() {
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
}

if [[ "$JSON" -eq 1 ]]; then
	preset_error=""
	if ! preset_error="$(validate_presets 2>&1 >/dev/null)"; then
		emit_error_json preset_invalid "$preset_error" 1
	fi
else
	validate_presets
fi

if [[ "$MODE" == "dryrun" ]]; then
	DRY_DIR="${DRY_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/townsmith-package.XXXXXX")}"
	write_version_json "$DRY_DIR/linux"
	write_manifest "$DRY_DIR/linux" "dryrun"
	LINUX_FILES="$MANIFEST_FILES"
	write_version_json "$DRY_DIR/windows"
	write_manifest "$DRY_DIR/windows" "dryrun"
	WINDOWS_FILES="$MANIFEST_FILES"
	MANIFESTS+=("$DRY_DIR/linux/manifest.json" "$DRY_DIR/windows/manifest.json")
	if [[ "$JSON" -eq 1 ]]; then
		emit_success_json dryrun dryrun
		exit 0
	fi
	echo "PACKAGE_MANIFEST status=ok version=$BUILD_VERSION commit=$BUILD_COMMIT target=dryrun files=$((LINUX_FILES + WINDOWS_FILES)) license=$LICENSE_STATE"
	echo "PACKAGE_BUILD status=ok presets=2 templates=$TEMPLATES mode=dryrun dir=$DRY_DIR"
	exit 0
fi

if [[ "$MODE" == "check" ]]; then
	if [[ "$JSON" -eq 1 ]]; then
		emit_success_json check "$TARGET"
		exit 0
	fi
	echo "PACKAGE_BUILD status=ok presets=2 templates=$TEMPLATES mode=check"
	exit 0
fi

if [[ "$TEMPLATES" != "yes" ]]; then
	if [[ "$JSON" -eq 1 ]]; then
		emit_error_json missing_templates "missing Godot $TEMPLATE_VERSION export templates (set GODOT_EXPORT_TEMPLATES)" 1
	fi
	echo "PACKAGE_BUILD status=error reason=missing_templates path=$TEMPLATE_ROOT" >&2
	echo "Install Godot $TEMPLATE_VERSION export templates or set GODOT_EXPORT_TEMPLATES." >&2
	exit 1
fi

case "$TARGET" in
	linux|windows|all) ;;
	*)
		if [[ "$JSON" -eq 1 ]]; then
			emit_error_json unknown_target "unknown target: $(bound_message "$TARGET" 64)" 2
		fi
		echo "Unknown target: $TARGET" >&2
		exit 2 ;;
esac

build_target() {
	local preset="$1" subdir="$2" output="$3" rc=0
	mkdir -p "$ROOT/build/$subdir"
	local abs="$ROOT/build/$subdir/$output"
	rm -f "$abs"
	if [[ "$JSON" -eq 1 ]]; then
		# Keep stdout reserved for the single JSON summary.
		"$GODOT_BIN" --headless --path "$ROOT/godot" --export-release "$preset" "$abs" >&2 || rc=$?
	else
		echo "Exporting $preset -> $abs"
		"$GODOT_BIN" --headless --path "$ROOT/godot" --export-release "$preset" "$abs" || rc=$?
	fi
	if [[ "$rc" -ne 0 ]]; then
		if [[ "$JSON" -eq 1 ]]; then
			emit_error_json export_failed "godot export failed preset=$preset exit=$rc" "$rc"
		fi
		exit "$rc"
	fi
	if [[ ! -s "$abs" ]]; then
		if [[ "$JSON" -eq 1 ]]; then
			emit_error_json empty_artifact "godot produced an empty artifact preset=$preset" 1
		fi
		echo "PACKAGE_BUILD status=error reason=empty_artifact preset=$preset" >&2
		exit 1
	fi
	[[ "$JSON" -eq 1 ]] || stat -c 'PACKAGE_BUILD_ARTIFACT preset=%n bytes=%s' "$abs" 2>/dev/null || true
	write_version_json "$ROOT/build/$subdir"
	write_manifest "$ROOT/build/$subdir" "$TARGET"
	ARTIFACTS+=("${abs#"$ROOT"/}")
	MANIFESTS+=("$ROOT/build/$subdir/manifest.json")
	if [[ "$JSON" -eq 0 ]]; then
		echo "PACKAGE_MANIFEST status=ok version=$BUILD_VERSION commit=$BUILD_COMMIT target=$TARGET files=$MANIFEST_FILES license=$LICENSE_STATE"
	fi
}

case "$TARGET" in
	linux) build_target "Linux" "linux" "townsmith.x86_64" ;;
	windows) build_target "Windows Desktop" "windows" "townsmith.exe" ;;
	all)
		build_target "Linux" "linux" "townsmith.x86_64"
		build_target "Windows Desktop" "windows" "townsmith.exe"
		;;
esac

if [[ "$JSON" -eq 1 ]]; then
	emit_success_json export "$TARGET"
else
	echo "PACKAGE_BUILD status=ok presets=2 templates=yes mode=export target=$TARGET"
fi
