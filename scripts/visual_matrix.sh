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
#   ./scripts/visual_matrix.sh --self-test           # fake capture, no Godot
#
# Options: --themes LIST, --scales LIST, --views LIST, --out DIR, --self-test.
# Environment: GODOT, VISUAL_MATRIX_DIR, VISUAL_MATRIX_TIMEOUT.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
OUT_DIR="${VISUAL_MATRIX_DIR:-/tmp/opencode/ui-matrix}"
CAPTURE_TIMEOUT="${VISUAL_MATRIX_TIMEOUT:-1800}"
THEMES=""
SCALES=""
VIEWS=""
SELF_TEST=0
OUT_SET=0

MATRIX_THEMES=(dark light high_contrast)
MATRIX_SCALES=(100 125 150 200)
DEFAULT_THEMES="dark,light,high_contrast"
DEFAULT_SCALES="100,150,200"
DEFAULT_VIEWS="main_menu,settings,hud,dashboard,build_catalog,district_panel"

usage() {
	cat <<'USAGE'
Usage: scripts/visual_matrix.sh [options]

  --themes LIST   Comma-separated themes (dark,light,high_contrast; default all)
  --scales LIST   Comma-separated UI scales (100,125,150,200; default 100,150,200)
  --views LIST    Comma-separated UI states (default all six)
  --out DIR       Output root (default: /tmp/opencode/ui-matrix)
  --self-test     Run fake-capture regression cases (no Godot or display)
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
			echo "visual_matrix: unknown $label: $item" >&2
			exit 2
		fi
		count=$((count + 1))
	done
	if [ "$count" -eq 0 ]; then
		echo "visual_matrix: $label selected no value" >&2
		exit 2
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
			echo "VISUAL_MATRIX status=error code=out_path_symlink path=$theme out=$OUT_DIR" >&2
			exit 1
		fi
		[ -d "$theme_dir" ] || continue
		for scale in "${MATRIX_SCALES[@]}"; do
			dir="$theme_dir/$scale"
			if [ -L "$dir" ]; then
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
			exit 1
		fi
	}

	require() {
		local name="$1"
		shift
		if ! "$@"; then
			echo "VISUAL_MATRIX_SELFTEST case=$name status=fail" >&2
			exit 1
		fi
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

	echo "VISUAL_MATRIX_SELFTEST cases=$cases status=ok"
}

while [ $# -gt 0 ]; do
	case "$1" in
		--themes)
			shift
			[ $# -gt 0 ] || { echo "visual_matrix: --themes needs a value" >&2; exit 2; }
			THEMES="$1"
			;;
		--scales)
			shift
			[ $# -gt 0 ] || { echo "visual_matrix: --scales needs a value" >&2; exit 2; }
			SCALES="$1"
			;;
		--views)
			shift
			[ $# -gt 0 ] || { echo "visual_matrix: --views needs a value" >&2; exit 2; }
			VIEWS="$1"
			;;
		--out)
			shift
			[ $# -gt 0 ] || { echo "visual_matrix: --out needs a value" >&2; exit 2; }
			OUT_DIR="$1"
			OUT_SET=1
			;;
		--self-test)
			[ "$SELF_TEST" -eq 0 ] || { echo "visual_matrix: duplicate --self-test" >&2; exit 2; }
			SELF_TEST=1
			;;
		-h|--help) usage; exit 0 ;;
		*)
			echo "visual_matrix: unknown option: $1" >&2
			usage >&2
			exit 2
			;;
	esac
	shift
done

if [ "$SELF_TEST" -eq 1 ]; then
	if [ -n "$THEMES" ] || [ -n "$SCALES" ] || [ -n "$VIEWS" ] || [ "$OUT_SET" -eq 1 ]; then
		echo "visual_matrix: --self-test cannot be combined with other options" >&2
		exit 2
	fi
	self_test
	exit 0
fi

if [ -z "$OUT_DIR" ]; then
	echo "visual_matrix: --out must not be empty" >&2
	exit 2
fi
while [ "$OUT_DIR" != "/" ] && [ "${OUT_DIR%/}" != "$OUT_DIR" ]; do
	OUT_DIR="${OUT_DIR%/}"
done
if [ "$OUT_DIR" = "/" ]; then
	echo "visual_matrix: refusing to use / as --out" >&2
	exit 2
fi

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "Godot binary not found: $GODOT_BIN (set GODOT=/path/to/godot)" >&2
	exit 2
fi
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
	echo "VISUAL_MATRIX status=error code=no_display (set DISPLAY or WAYLAND_DISPLAY, or run under xvfb-run)" >&2
	exit 2
fi

validate_axis theme "$THEMES" "$DEFAULT_THEMES" "${MATRIX_THEMES[@]}"
validate_axis scale "$SCALES" "$DEFAULT_SCALES" "${MATRIX_SCALES[@]}"
validate_axis view "$VIEWS" "$DEFAULT_VIEWS" \
	main_menu settings hud dashboard build_catalog district_panel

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
	echo "VISUAL_MATRIX status=error code=out_dir out=$OUT_DIR" >&2
	exit 1
fi

WORK_DIR="${VISUAL_MATRIX_WORK_DIR:-/tmp/opencode/townsmith-visual-matrix/work}"
SHARED_HOME="$WORK_DIR/home"
rm -rf "$WORK_DIR"
mkdir -p "$SHARED_HOME/data" "$SHARED_HOME/config" "$SHARED_HOME/cache"
CAPTURE_DIR="$WORK_DIR/out"
mkdir -p "$CAPTURE_DIR"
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
	echo "VISUAL_MATRIX status=error code=capture_failed exit=$status log=$LOG" >&2
	tail -n 20 "$LOG" >&2 || true
	exit 1
fi
if ! grep -q '^VISUAL_CAPTURE status=ok ' "$LOG"; then
	echo "VISUAL_MATRIX status=error code=capture_marker log=$LOG" >&2
	tail -n 20 "$LOG" >&2 || true
	exit 1
fi
if grep -q '^VISUAL_CAPTURE_COMBO .* status=error' "$LOG"; then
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
	echo "VISUAL_MATRIX status=error code=unexpected_output count=${#unexpected[@]} log=$LOG" >&2
	printf 'unexpected=%s\n' "${unexpected[@]}" >&2
	exit 1
fi

clean_matrix_outputs
for rel in "${EXPECTED_REL[@]}"; do
	dest="$OUT_DIR/$rel"
	mkdir -p "$(dirname "$dest")"
	cp -- "$CAPTURE_DIR/$rel" "$dest"
done

IMAGES="${#EXPECTED_REL[@]}"
COMBOS="$(grep -c '^VISUAL_CAPTURE_COMBO ' "$LOG" || true)"
grep '^VISUAL_CAPTURE_COMBO ' "$LOG" || true
echo "VISUAL_MATRIX status=ok combos=$COMBOS images=$IMAGES out=$OUT_DIR log=$LOG"
