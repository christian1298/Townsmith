#!/usr/bin/env bash
# Full UI capture matrix for manual visual review (docs/13 §7.3).
#
# Renders the six UI states (main menu, Settings overlay, HUD, F1 dashboard,
# Build catalog modal, District overview) for every theme x UI-scale cell:
#
#   dark, light, high_contrast  x  100, 150, 200  x  6 views = 54 PNGs
#
# into /tmp/opencode/ui-matrix/<theme>/<scale>/<view>.png (override with
# VISUAL_MATRIX_DIR). The matrix is a review aid, not a gate: it has no
# baseline or manifest and never writes into the repository.
#
# Output ownership: the matrix owns only <out>/<theme>/<scale>/*.png. Captures
# render into an isolated staging directory; on success, stale matrix PNGs in
# those directories are removed and only the files produced by the current
# requested themes x scales x views are published. Other files under <out> are
# left untouched and never counted. `images=` is therefore the current run's
# output count, and missing or unexpected matrix PNGs fail instead of being
# silently attributed to the run. Matrix path components that are symlinks are
# refused rather than followed.
#
# The three themes are the three Settings Theme modes (dark, light,
# high_contrast; docs/13 §7.1). The separate high_contrast *color mode* is not
# part of this axis.
#
# Display-backed only, like scripts/visual_regression.sh: Godot's headless
# driver is the dummy renderer and cannot read back a viewport texture. The
# script reuses the same deterministic setup (fixed world state, reduced
# motion, English, isolated user://) through godot/visual_capture.gd.
#
#   ./scripts/visual_matrix.sh                       # full 3 x 3 x 6 matrix
#   ./scripts/visual_matrix.sh --themes dark,light
#   ./scripts/visual_matrix.sh --scales 100,200
#   ./scripts/visual_matrix.sh --views hud,dashboard
#   ./scripts/visual_matrix.sh --themes dark --json
#   ./scripts/visual_matrix.sh --self-test           # fake capture, no Godot
#
# Options: --themes LIST, --scales LIST, --views LIST, --out DIR, --json,
# --self-test. Environment: GODOT, VISUAL_MATRIX_DIR, VISUAL_MATRIX_TIMEOUT.
#
# --json replaces the text markers on stdout with exactly one compact strict
# JSON object. Capture child output stays in the work log (never stdout):
#   success:  {"status":"ok","combos":N,"images":N,"out":"<out>"}
#   failure:  {"status":"error","code":"<stable code>","message":"<bounded>"}
#   self-test: {"status":"ok","cases":N}
# `combos` counts the theme x scale captures and `images` the current run's
# published PNGs, matching the text marker semantics. Every numeric field is a
# validated non-negative integer serialized with JSON NaN/Infinity rejection;
# messages are collapsed to one line and bounded to 512 characters. Errors keep
# the text mode exit code. Strict arguments reject duplicate flags,
# --json=VALUE, missing option values, unknown options, and stray positionals;
# usage failures exit 2 with code invalid_arguments.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
OUT_DIR="${VISUAL_MATRIX_DIR:-/tmp/opencode/ui-matrix}"
CAPTURE_TIMEOUT="${VISUAL_MATRIX_TIMEOUT:-1800}"
THEMES=""
SCALES=""
VIEWS=""
THEMES_SET=0
SCALES_SET=0
VIEWS_SET=0
SELF_TEST=0
OUT_SET=0
HELP=0
JSON=0
JSON_HINT=0

for arg in "$@"; do
	case "$arg" in
		--json | --json=*) JSON_HINT=1 ;;
	esac
done

MATRIX_THEMES=(dark light high_contrast)
MATRIX_SCALES=(100 125 150 200)
DEFAULT_THEMES="dark,light,high_contrast"
DEFAULT_SCALES="100,150,200"
DEFAULT_VIEWS="main_menu,settings,hud,dashboard,build_catalog,district_panel"

# Collapse a diagnostic into one bounded single line.
bounded_text() {
	local text="$1" limit="${2:-512}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	text="${text//$'\t'/ }"
	if (( ${#text} > limit )); then
		text="${text:0:limit-3}..."
	fi
	printf '%s' "$text"
}

emit_error_json() {
	local code="$1" message
	message="$(bounded_text "$2" 512)"
	python3 - "$code" "$message" <<'PY'
import json
import sys

code, message = sys.argv[1], sys.argv[2]
doc = {"status": "error", "code": code, "message": message}
print(json.dumps(doc, separators=(",", ":"), ensure_ascii=True, allow_nan=False))
PY
}

emit_success_json() {
	local combos="$1" images="$2" out
	out="$(bounded_text "$3" 512)"
	python3 - "$combos" "$images" "$out" <<'PY'
import json
import sys


def non_negative(name, raw):
    if not raw.isdigit():
        raise SystemExit(f"invalid {name}: {raw!r}")
    return int(raw, 10)


combos = non_negative("combos", sys.argv[1])
images = non_negative("images", sys.argv[2])
out = sys.argv[3]
doc = {"status": "ok", "combos": combos, "images": images, "out": out}
print(json.dumps(doc, separators=(",", ":"), ensure_ascii=True, allow_nan=False))
PY
}

emit_selftest_json() {
	local cases
	cases="$(bounded_text "$1" 32)"
	python3 - "$cases" <<'PY'
import json
import sys

raw = sys.argv[1]
if not raw.isdigit():
    raise SystemExit(f"invalid cases: {raw!r}")
doc = {"status": "ok", "cases": int(raw, 10)}
print(json.dumps(doc, separators=(",", ":"), ensure_ascii=True, allow_nan=False))
PY
}

json_fail() {
	local code="$1" exit_code="$2" message
	message="$(bounded_text "$3" 512)"
	printf 'visual_matrix: %s: %s\n' "$code" "$message" >&2
	emit_error_json "$code" "$message"
	exit "$exit_code"
}

usage() {
	cat <<'USAGE'
Usage: scripts/visual_matrix.sh [options]

  --themes LIST   Comma-separated themes (dark,light,high_contrast; default all)
  --scales LIST   Comma-separated UI scales (100,125,150,200; default 100,150,200)
  --views LIST    Comma-separated UI states (default all six)
  --out DIR       Output root (default: /tmp/opencode/ui-matrix)
  --json          Print exactly one compact strict-JSON object on stdout
  --self-test     Run fake-capture regression cases (no Godot or display;
                  combine with --json for {"status":"ok","cases":N})
  -h, --help      Show this help

Writes <out>/<theme>/<scale>/<view>.png at 1920x1080 and never commits PNGs.
Only <out>/<theme>/<scale>/*.png is managed; stale matrix PNGs are removed on
success and other files under <out> are left untouched.
Requires Godot 4.7+ and a display (DISPLAY, WAYLAND_DISPLAY, or xvfb-run).
USAGE
}

trim() {
	local value="$1"
	value="${value#"${value%%[![:space:]]*}"}"
	value="${value%"${value##*[![:space:]]}"}"
	printf '%s' "$value"
}

# list_values RAW FALLBACK -> one trimmed non-empty item per line.
list_values() {
	local raw="$1" fallback="$2" item
	local source="${raw:-$fallback}"
	local -a parts=()
	IFS=',' read -r -a parts <<< "$source"
	for item in "${parts[@]}"; do
		item="$(trim "$item")"
		[ -n "$item" ] || continue
		printf '%s\n' "$item"
	done
}

usage_error() {
	local message="$1" show_usage="${2:-0}" bounded_message
	bounded_message="$(bounded_text "$message" 240)"
	printf 'visual_matrix: %s\n' "$bounded_message" >&2
	if [ "$show_usage" -eq 1 ] && [ "$JSON_HINT" -eq 0 ]; then
		usage >&2
	fi
	if [ "$JSON_HINT" -eq 1 ]; then
		emit_error_json invalid_arguments "$(bounded_text "$message" 512)"
	fi
	exit 2
}

# validate_axis LABEL RAW FALLBACK ALLOWED...
validate_axis() {
	local label="$1" raw="$2" fallback="$3"
	shift 3
	local -a allowed=("$@")
	local -a values=()
	local item candidate ok=0 count=0
	mapfile -t values < <(list_values "$raw" "$fallback")
	for item in "${values[@]}"; do
		ok=0
		for candidate in "${allowed[@]}"; do
			if [ "$item" = "$candidate" ]; then
				ok=1
				break
			fi
		done
		if [ "$ok" -ne 1 ]; then
			usage_error "unknown $label: $item" 0
		fi
		count=$((count + 1))
	done
	if [ "$count" -eq 0 ]; then
		usage_error "$label selected no value" 0
	fi
}

# clean_matrix_outputs
# Remove only PNG files in the managed matrix layout under OUT_DIR. Never
# follows or removes symlinked matrix directories, and leaves every other file
# under OUT_DIR alone.
clean_matrix_outputs() {
	local theme scale theme_dir dir
	for theme in "${MATRIX_THEMES[@]}"; do
		theme_dir="$OUT_DIR/$theme"
		if [ -L "$theme_dir" ]; then
			if [ "$JSON_HINT" -eq 1 ]; then
				json_fail out_path_symlink 1 "matrix theme path is a symlink: $theme"
			fi
			echo "VISUAL_MATRIX status=error code=out_path_symlink path=$theme out=$OUT_DIR" >&2
			exit 1
		fi
		[ -d "$theme_dir" ] || continue
		for scale in "${MATRIX_SCALES[@]}"; do
			dir="$theme_dir/$scale"
			if [ -L "$dir" ]; then
				if [ "$JSON_HINT" -eq 1 ]; then
					json_fail out_path_symlink 1 "matrix scale path is a symlink: $theme/$scale"
				fi
				echo "VISUAL_MATRIX status=error code=out_path_symlink path=$theme/$scale out=$OUT_DIR" >&2
				exit 1
			fi
			[ -d "$dir" ] || continue
			find "$dir" -mindepth 1 -maxdepth 1 \( -type f -o -type l \) -name '*.png' -delete
		done
	done
}

self_test() {
	local tmp fake_bin fake cases=0
	tmp="$(mktemp -d "${TMPDIR:-/tmp}/townsmith-visual-matrix-selftest.XXXXXX")"
	trap 'rm -rf "${tmp:-}"' EXIT
	fake_bin="$tmp/bin"
	fake="$fake_bin/godot"
	mkdir -p "$fake_bin"

	cat > "$fake" <<'FAKE'
#!/usr/bin/env bash
# Deterministic fake Godot for visual_matrix.sh --self-test.
set -euo pipefail
out=""
matrix=0
themes="dark,light,high_contrast"
scales="100,150,200"
views="main_menu,settings,hud,dashboard,build_catalog,district_panel"
after_sep=0
while (($#)); do
	arg="$1"
	shift
	if [[ "$arg" == "--" ]]; then
		after_sep=1
		continue
	fi
	((after_sep)) || continue
	case "$arg" in
		--out) out="${1:-}"; shift || true ;;
		--matrix) matrix=1 ;;
		--themes) themes="${1:-}"; shift || true ;;
		--scales) scales="${1:-}"; shift || true ;;
		--views) views="${1:-}"; shift || true ;;
	esac
done
[[ -n "$out" && "$matrix" == 1 ]] || { echo "fake godot: missing out/matrix" >&2; exit 9; }
IFS=',' read -r -a theme_arr <<<"$themes"
IFS=',' read -r -a scale_arr <<<"$scales"
IFS=',' read -r -a view_arr <<<"$views"
total=0
for theme in "${theme_arr[@]}"; do
	for scale in "${scale_arr[@]}"; do
		dir="$out/$theme/$scale"
		mkdir -p "$dir"
		combo_views=0
		for view in "${view_arr[@]}"; do
			combo_views=$((combo_views + 1))
			total=$((total + 1))
			if [[ "${FAKE_MATRIX_MODE:-ok}" == "missing" && "$theme/$scale/$view" == "${FAKE_MATRIX_SKIP:-}" ]]; then
				continue
			fi
			printf 'fake-png' > "$dir/$view.png"
		done
		if [[ "${FAKE_MATRIX_MODE:-ok}" == "unexpected" && "$theme/$scale" == "dark/100" ]]; then
			printf 'extra' > "$dir/extra.png"
		fi
		echo "VISUAL_CAPTURE_COMBO theme=$theme scale=$scale views=$combo_views status=ok"
	done
done
echo "VISUAL_CAPTURE status=ok views=$total out=$out"
FAKE
	chmod +x "$fake"

	LAST_OUT=""
	LAST_ERR=""
	run_matrix() {
		local name="$1" expected_rc="$2" out="$3"
		shift 3
		local log="$tmp/$name.out" err="$tmp/$name.err" rc=0
		set +e
		GODOT="$fake" DISPLAY=:0 VISUAL_MATRIX_WORK_DIR="$tmp/work-$name" \
			FAKE_MATRIX_MODE="${FAKE_MATRIX_MODE:-ok}" \
			FAKE_MATRIX_SKIP="${FAKE_MATRIX_SKIP:-}" \
			bash "$ROOT/scripts/visual_matrix.sh" --out "$out" "$@" >"$log" 2>"$err"
		rc=$?
		set -e
		LAST_OUT="$log"
		LAST_ERR="$err"
		if [ "$rc" -ne "$expected_rc" ]; then
			echo "VISUAL_MATRIX_SELFTEST case=$name status=fail reason=exit_$rc" >&2
			cat "$log" "$err" >&2
			if [ "$JSON" -eq 1 ]; then
				emit_error_json selftest_failed "self-test case $name failed: exit $rc (expected $expected_rc)"
			fi
			exit 1
		fi
	}

	require() {
		local name="$1"
		shift
		if ! "$@"; then
			echo "VISUAL_MATRIX_SELFTEST case=$name status=fail" >&2
			if [ "$JSON" -eq 1 ]; then
				emit_error_json selftest_failed "self-test case $name failed"
			fi
			exit 1
		fi
	}

	# Strict JSON validator: exactly one trailing-newline-terminated line,
	# parseable with NaN/Infinity constants rejected, canonical compact encoding.
	json_check() {
		python3 - "$@" <<'PY'
import json
import math
import sys

path, mode = sys.argv[1], sys.argv[2]
raw = open(path, "rb").read()
if raw.count(b"\n") != 1 or not raw.endswith(b"\n"):
    raise SystemExit("expected exactly one trailing-newline-terminated line")
text = raw.decode("utf-8")


def reject_constant(token):
    raise ValueError(f"non_finite_constant={token}")


def finite_float(token):
    value = float(token)
    if not math.isfinite(value):
        raise ValueError(f"non_finite_number={token[:32]}")
    return value


doc = json.loads(text, parse_constant=reject_constant, parse_float=finite_float)
if not isinstance(doc, dict):
    raise SystemExit("JSON document is not an object")


def expected_count(name, raw_count):
    if not raw_count.isdigit():
        raise SystemExit(f"invalid expected {name}: {raw_count!r}")
    return int(raw_count, 10)


if mode == "ok":
    out = sys.argv[3]
    combos = expected_count("combos", sys.argv[4])
    images = expected_count("images", sys.argv[5])
    if list(doc) != ["status", "combos", "images", "out"]:
        raise SystemExit(f"unexpected success keys: {list(doc)}")
    if (
        doc["status"] != "ok"
        or type(doc["combos"]) is not int
        or doc["combos"] != combos
        or type(doc["images"]) is not int
        or doc["images"] != images
        or doc["out"] != out
    ):
        raise SystemExit(f"unexpected success object: {doc!r}")
elif mode == "error":
    code = sys.argv[3]
    if list(doc) != ["status", "code", "message"]:
        raise SystemExit(f"unexpected error keys: {list(doc)}")
    message = doc["message"]
    if (
        doc["status"] != "error"
        or doc["code"] != code
        or not isinstance(message, str)
        or not message
        or len(message) > 512
        or "\n" in message
        or "\r" in message
    ):
        raise SystemExit(f"unexpected error object: {doc!r}")
elif mode == "selftest":
    if list(doc) != ["status", "cases"]:
        raise SystemExit(f"unexpected selftest keys: {list(doc)}")
    if (
        doc["status"] != "ok"
        or type(doc["cases"]) is not int
        or doc["cases"] <= 0
    ):
        raise SystemExit(f"unexpected selftest object: {doc!r}")
else:
    raise SystemExit(f"unknown mode: {mode}")

canonical = (
    json.dumps(doc, separators=(",", ":"), ensure_ascii=True, allow_nan=False)
    + "\n"
)
if text != canonical:
    raise SystemExit("not canonical compact JSON")
PY
	}

	# 1. Stale matrix PNGs are removed and not counted; unrelated files stay.
	local out1="$tmp/out-stale"
	mkdir -p "$out1/dark/100" "$out1/keep"
	printf 'stale' > "$out1/dark/100/stale.png"
	printf 'old' > "$out1/dark/100/main_menu.png"
	printf 'keep' > "$out1/notes.txt"
	printf 'keep' > "$out1/keep/photo.png"
	run_matrix stale 0 "$out1" --themes dark --scales 100 --views hud
	require stale grep -q "VISUAL_MATRIX status=ok combos=1 images=1 out=$out1 " "$LAST_OUT"
	require stale test ! -e "$out1/dark/100/stale.png"
	require stale test ! -e "$out1/dark/100/main_menu.png"
	require stale test -f "$out1/dark/100/hud.png"
	require stale test "$(cat "$out1/notes.txt")" = keep
	require stale test -f "$out1/keep/photo.png"
	cases=$((cases + 1))

	# 2. A partial rerun replaces the previous full matrix instead of leaving
	#    old theme/scale/view PNGs behind.
	local out2="$tmp/out-partial"
	run_matrix full 0 "$out2"
	require full grep -q "VISUAL_MATRIX status=ok combos=9 images=54 " "$LAST_OUT"
	require full test "$(find "$out2" -name '*.png' -type f | wc -l | tr -d ' ')" -eq 54
	run_matrix partial 0 "$out2" --themes dark --scales 100 --views hud
	require partial grep -q "VISUAL_MATRIX status=ok combos=1 images=1 " "$LAST_OUT"
	require partial test -f "$out2/dark/100/hud.png"
	require partial test ! -e "$out2/light/100/hud.png"
	require partial test ! -e "$out2/dark/150/hud.png"
	require partial test "$(find "$out2" -name '*.png' -type f | wc -l | tr -d ' ')" -eq 1
	cases=$((cases + 1))

	# 3. A capture that claims success without its expected PNG fails.
	local out3="$tmp/out-missing"
	FAKE_MATRIX_MODE=missing FAKE_MATRIX_SKIP=dark/100/hud \
		run_matrix missing 1 "$out3" --themes dark --scales 100 --views hud
	require missing grep -q 'code=missing_output' "$LAST_ERR"
	require missing test ! -e "$out3/dark/100/hud.png"
	cases=$((cases + 1))

	# 4. An unexpected PNG in the matrix layout is rejected, not published.
	local out4="$tmp/out-unexpected"
	FAKE_MATRIX_MODE=unexpected \
		run_matrix unexpected 1 "$out4" --themes dark --scales 100 --views hud
	require unexpected grep -q 'code=unexpected_output' "$LAST_ERR"
	require unexpected test ! -e "$out4/dark/100/extra.png"
	cases=$((cases + 1))

	# 5. Symlinked matrix directories are refused and their targets untouched.
	local out5="$tmp/out-symlink" outside5="$tmp/outside5"
	mkdir -p "$out5" "$outside5/100"
	printf 'outside' > "$outside5/100/hud.png"
	ln -s "$outside5" "$out5/dark"
	run_matrix symlink 1 "$out5" --themes dark --scales 100 --views hud
	require symlink grep -q 'code=out_path_symlink' "$LAST_ERR"
	require symlink test "$(cat "$outside5/100/hud.png")" = outside
	cases=$((cases + 1))

	# 6. --json success: one compact strict JSON object with canonical key order,
	#    run-scoped counts, empty stderr, and deterministic repeated output.
	local out6="$tmp/out-json-ok" saved6="$tmp/json-ok-first.json"
	run_matrix json-ok 0 "$out6" --json --themes dark,light --scales 100,150 --views hud,dashboard
	require json-ok test ! -s "$LAST_ERR"
	require json-ok json_check "$LAST_OUT" ok "$out6" 4 8
	require json-ok test "$(find "$out6" -name '*.png' -type f | wc -l | tr -d ' ')" -eq 8
	cp "$LAST_OUT" "$saved6"
	run_matrix json-ok-repeat 0 "$out6" --json --themes dark,light --scales 100,150 --views hud,dashboard
	require json-ok-repeat test ! -s "$LAST_ERR"
	require json-ok-repeat cmp "$saved6" "$LAST_OUT"
	require json-ok-repeat json_check "$LAST_OUT" ok "$out6" 4 8
	cases=$((cases + 1))

	# 7. --self-test --json emits one strict JSON self-test object (nested child
	#    skips this case so the recursion terminates deterministically).
	if [ -z "${VISUAL_MATRIX_SELFTEST_CHILD:-}" ]; then
		local child7_out="$tmp/selftest-json.out" child7_err="$tmp/selftest-json.err"
		local child7_rc=0
		set +e
		VISUAL_MATRIX_SELFTEST_CHILD=1 bash "$ROOT/scripts/visual_matrix.sh" --self-test --json \
			>"$child7_out" 2>"$child7_err"
		child7_rc=$?
		set -e
		if [ "$child7_rc" -ne 0 ]; then
			echo "VISUAL_MATRIX_SELFTEST case=json-selftest status=fail reason=exit_$child7_rc" >&2
			cat "$child7_out" "$child7_err" >&2
			if [ "$JSON" -eq 1 ]; then
				emit_error_json selftest_failed "json selftest child exited $child7_rc"
			fi
			exit 1
		fi
		require json-selftest test ! -s "$child7_err"
		require json-selftest json_check "$child7_out" selftest
		cases=$((cases + 1))
	fi

	# 8. --json error paths stay one strict error object on stdout with the
	#    same exit code and unchanged publish behavior.
	local out8="$tmp/out-json-missing"
	FAKE_MATRIX_MODE=missing FAKE_MATRIX_SKIP=dark/100/hud \
		run_matrix json-missing 1 "$out8" --json --themes dark --scales 100 --views hud
	require json-missing json_check "$LAST_OUT" error missing_output
	require json-missing test -s "$LAST_ERR"
	require json-missing test ! -e "$out8/dark/100/hud.png"
	cases=$((cases + 1))

	local out9="$tmp/out-json-unexpected"
	FAKE_MATRIX_MODE=unexpected \
		run_matrix json-unexpected 1 "$out9" --json --themes dark --scales 100 --views hud
	require json-unexpected json_check "$LAST_OUT" error unexpected_output
	require json-unexpected test -s "$LAST_ERR"
	require json-unexpected test ! -e "$out9/dark/100/extra.png"
	cases=$((cases + 1))

	local out10="$tmp/out-json-symlink" outside10="$tmp/outside-json-symlink"
	mkdir -p "$out10" "$outside10/100"
	printf 'outside' > "$outside10/100/hud.png"
	ln -s "$outside10" "$out10/dark"
	run_matrix json-symlink 1 "$out10" --json --themes dark --scales 100 --views hud
	require json-symlink json_check "$LAST_OUT" error out_path_symlink
	require json-symlink test "$(cat "$outside10/100/hud.png")" = outside
	cases=$((cases + 1))

	# 9. Strict arguments remain strict with --json and emit parseable errors.
	local out11="$tmp/out-json-args"
	run_matrix json-dup 2 "$out11" --json --json --themes dark --scales 100 --views hud
	require json-dup json_check "$LAST_OUT" error invalid_arguments
	run_matrix json-eq 2 "$out11" --json=1 --themes dark --scales 100 --views hud
	require json-eq json_check "$LAST_OUT" error invalid_arguments
	run_matrix json-unknown 2 "$out11" --json --bogus
	require json-unknown json_check "$LAST_OUT" error invalid_arguments
	run_matrix json-axis 2 "$out11" --json --themes bogus --scales 100 --views hud
	require json-axis json_check "$LAST_OUT" error invalid_arguments
	run_matrix json-value 2 "$out11" --json --themes dark --scales 100 --views
	require json-value json_check "$LAST_OUT" error invalid_arguments
	run_matrix json-selftest-combo 2 "$out11" --json --self-test --views hud
	require json-selftest-combo json_check "$LAST_OUT" error invalid_arguments
	require json-value test ! -e "$out11"
	cases=$((cases + 1))

	if [ "$JSON" -eq 1 ]; then
		emit_selftest_json "$cases"
	else
		echo "VISUAL_MATRIX_SELFTEST cases=$cases status=ok"
	fi
}

while [ $# -gt 0 ]; do
	case "$1" in
		--themes)
			[ "$THEMES_SET" -eq 0 ] || usage_error "duplicate argument: --themes"
			[ $# -ge 2 ] && [ "${2#-}" = "$2" ] || usage_error "--themes needs a value"
			THEMES="$2"
			THEMES_SET=1
			shift 2
			;;
		--scales)
			[ "$SCALES_SET" -eq 0 ] || usage_error "duplicate argument: --scales"
			[ $# -ge 2 ] && [ "${2#-}" = "$2" ] || usage_error "--scales needs a value"
			SCALES="$2"
			SCALES_SET=1
			shift 2
			;;
		--views)
			[ "$VIEWS_SET" -eq 0 ] || usage_error "duplicate argument: --views"
			[ $# -ge 2 ] && [ "${2#-}" = "$2" ] || usage_error "--views needs a value"
			VIEWS="$2"
			VIEWS_SET=1
			shift 2
			;;
		--out)
			[ "$OUT_SET" -eq 0 ] || usage_error "duplicate argument: --out"
			[ $# -ge 2 ] && [ "${2#-}" = "$2" ] || usage_error "--out needs a value"
			OUT_DIR="$2"
			OUT_SET=1
			shift 2
			;;
		--json)
			[ "$JSON" -eq 0 ] || usage_error "duplicate argument: --json"
			JSON=1
			shift
			;;
		--json=*)
			usage_error "invalid argument: $1"
			;;
		--self-test)
			[ "$SELF_TEST" -eq 0 ] || usage_error "duplicate --self-test"
			SELF_TEST=1
			shift
			;;
		--self-test=*)
			usage_error "invalid argument: $1"
			;;
		-h|--help)
			[ "$HELP" -eq 0 ] || usage_error "duplicate argument: $1"
			HELP=1
			shift
			;;
		-*)
			usage_error "unknown option: $1" 1
			;;
		*)
			usage_error "unknown option: $1" 1
			;;
	esac
done

if [ "$HELP" -eq 1 ]; then
	if [ "$JSON_HINT" -eq 1 ]; then
		usage_error "--help cannot be combined with --json" 0
	fi
	usage
	exit 0
fi

if [ "$SELF_TEST" -eq 1 ]; then
	if [ "$THEMES_SET" -ne 0 ] || [ "$SCALES_SET" -ne 0 ] || [ "$VIEWS_SET" -ne 0 ] || [ "$OUT_SET" -ne 0 ]; then
		usage_error "--self-test cannot be combined with other options" 0
	fi
	self_test
	exit 0
fi

if [ -z "$OUT_DIR" ]; then
	usage_error "--out must not be empty" 0
fi
while [ "$OUT_DIR" != "/" ] && [ "${OUT_DIR%/}" != "$OUT_DIR" ]; do
	OUT_DIR="${OUT_DIR%/}"
done
if [ "$OUT_DIR" = "/" ]; then
	usage_error "refusing to use / as --out" 0
fi

validate_axis theme "$THEMES" "$DEFAULT_THEMES" "${MATRIX_THEMES[@]}"
validate_axis scale "$SCALES" "$DEFAULT_SCALES" "${MATRIX_SCALES[@]}"
validate_axis view "$VIEWS" "$DEFAULT_VIEWS" \
	main_menu settings hud dashboard build_catalog district_panel

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	if [ "$JSON_HINT" -eq 1 ]; then
		json_fail godot_missing 2 "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)"
	fi
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
	if [ "$JSON_HINT" -eq 1 ]; then
		json_fail no_display 2 "DISPLAY or WAYLAND_DISPLAY is not set (or run under xvfb-run)"
	fi
	echo "VISUAL_MATRIX status=error code=no_display (set DISPLAY or WAYLAND_DISPLAY, or run under xvfb-run)" >&2
	exit 2
fi

mapfile -t theme_values < <(list_values "$THEMES" "$DEFAULT_THEMES")
mapfile -t scale_values < <(list_values "$SCALES" "$DEFAULT_SCALES")
mapfile -t view_values < <(list_values "$VIEWS" "$DEFAULT_VIEWS")

expected_all=()
for theme in "${theme_values[@]}"; do
	for scale in "${scale_values[@]}"; do
		for view in "${view_values[@]}"; do
			expected_all+=("$theme/$scale/$view.png")
		done
	done
done
EXPECTED_REL=()
mapfile -t EXPECTED_REL < <(printf '%s\n' "${expected_all[@]}" | LC_ALL=C sort -u)

if ! mkdir -p "$OUT_DIR" 2>/dev/null || [ ! -d "$OUT_DIR" ]; then
	if [ "$JSON_HINT" -eq 1 ]; then
		json_fail out_dir 1 "cannot create output directory"
	fi
	echo "VISUAL_MATRIX status=error code=out_dir out=$OUT_DIR" >&2
	exit 1
fi

WORK_DIR="${VISUAL_MATRIX_WORK_DIR:-/tmp/opencode/townsmith-visual-matrix/work}"
SHARED_HOME="$WORK_DIR/home"
CAPTURE_DIR="$WORK_DIR/out"
if ! rm -rf "$WORK_DIR" 2>/dev/null \
	|| ! mkdir -p "$SHARED_HOME/data" "$SHARED_HOME/config" "$SHARED_HOME/cache" "$CAPTURE_DIR" 2>/dev/null; then
	if [ "$JSON_HINT" -eq 1 ]; then
		json_fail work_dir 1 "cannot prepare capture work directory"
	fi
	echo "VISUAL_MATRIX status=error code=work_dir work=$WORK_DIR" >&2
	exit 1
fi
LOG="$WORK_DIR/capture.log"

extra_args=(--matrix)
if [ -n "$THEMES" ]; then
	extra_args+=(--themes "$THEMES")
fi
if [ -n "$SCALES" ]; then
	extra_args+=(--scales "$SCALES")
fi
if [ -n "$VIEWS" ]; then
	extra_args+=(--views "$VIEWS")
fi

status=0
set +e
XDG_DATA_HOME="$SHARED_HOME/data" \
	XDG_CONFIG_HOME="$SHARED_HOME/config" \
	XDG_CACHE_HOME="$SHARED_HOME/cache" \
	timeout "${CAPTURE_TIMEOUT}s" "$GODOT_BIN" \
		--path "$ROOT/godot" \
		--audio-driver Dummy \
		res://visual_capture.tscn -- \
		--out "$CAPTURE_DIR" "${extra_args[@]}" >"$LOG" 2>&1
status=$?
set -e
if [ $status -ne 0 ]; then
	if [ "$JSON_HINT" -eq 1 ]; then
		json_fail capture_failed 1 "capture process failed with exit=$status"
	fi
	echo "VISUAL_MATRIX status=error code=capture_failed exit=$status log=$LOG" >&2
	tail -n 20 "$LOG" >&2 || true
	exit 1
fi
if ! grep -q '^VISUAL_CAPTURE status=ok ' "$LOG"; then
	if [ "$JSON_HINT" -eq 1 ]; then
		json_fail capture_marker 1 "capture log lacks a VISUAL_CAPTURE status=ok marker"
	fi
	echo "VISUAL_MATRIX status=error code=capture_marker log=$LOG" >&2
	tail -n 20 "$LOG" >&2 || true
	exit 1
fi
if grep -q '^VISUAL_CAPTURE_COMBO .* status=error' "$LOG"; then
	if [ "$JSON_HINT" -eq 1 ]; then
		json_fail capture_combo 1 "capture reported a failed combo"
	fi
	echo "VISUAL_MATRIX status=error code=capture_combo log=$LOG" >&2
	grep '^VISUAL_CAPTURE_COMBO .* status=error' "$LOG" >&2 || true
	exit 1
fi

missing=()
for rel in "${EXPECTED_REL[@]}"; do
	if [ ! -f "$CAPTURE_DIR/$rel" ]; then
		missing+=("$rel")
	fi
done
if [ "${#missing[@]}" -gt 0 ]; then
	if [ "$JSON_HINT" -eq 1 ]; then
		json_fail missing_output 1 "missing matrix outputs: count=${#missing[@]}"
	fi
	echo "VISUAL_MATRIX status=error code=missing_output count=${#missing[@]} log=$LOG" >&2
	printf 'missing=%s\n' "${missing[@]}" >&2
	exit 1
fi

declare -A expected_set=()
for rel in "${EXPECTED_REL[@]}"; do
	expected_set["$rel"]=1
done
unexpected=()
for theme in "${MATRIX_THEMES[@]}"; do
	for scale in "${MATRIX_SCALES[@]}"; do
		dir="$CAPTURE_DIR/$theme/$scale"
		[ -d "$dir" ] || continue
		while IFS= read -r -d '' path; do
			rel="${path#"$CAPTURE_DIR"/}"
			if [ -z "${expected_set[$rel]+x}" ]; then
				unexpected+=("$rel")
			fi
		done < <(find "$dir" -mindepth 1 -maxdepth 1 \( -type f -o -type l \) -name '*.png' -print0)
	done
done
if [ "${#unexpected[@]}" -gt 0 ]; then
	if [ "$JSON_HINT" -eq 1 ]; then
		json_fail unexpected_output 1 "unexpected matrix outputs: count=${#unexpected[@]}"
	fi
	echo "VISUAL_MATRIX status=error code=unexpected_output count=${#unexpected[@]} log=$LOG" >&2
	printf 'unexpected=%s\n' "${unexpected[@]}" >&2
	exit 1
fi

clean_matrix_outputs
for rel in "${EXPECTED_REL[@]}"; do
	dest="$OUT_DIR/$rel"
	if ! mkdir -p "$(dirname "$dest")" || ! cp -- "$CAPTURE_DIR/$rel" "$dest"; then
		if [ "$JSON_HINT" -eq 1 ]; then
			json_fail publish_failed 1 "cannot publish matrix output: $rel"
		fi
		echo "VISUAL_MATRIX status=error code=publish_failed path=$rel out=$OUT_DIR" >&2
		exit 1
	fi
done

IMAGES="${#EXPECTED_REL[@]}"
COMBOS="$(grep -c '^VISUAL_CAPTURE_COMBO ' "$LOG" || true)"
if [ "$JSON_HINT" -eq 1 ]; then
	emit_success_json "$COMBOS" "$IMAGES" "$OUT_DIR"
else
	grep '^VISUAL_CAPTURE_COMBO ' "$LOG" || true
	echo "VISUAL_MATRIX status=ok combos=$COMBOS images=$IMAGES out=$OUT_DIR log=$LOG"
fi
