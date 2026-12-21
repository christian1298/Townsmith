#!/usr/bin/env bash
# Core microbenchmark suite.
#
# Usage:
#   ./scripts/bench_core.sh [RUNS]
#   ./scripts/bench_core.sh [RUNS] --json
#   ./scripts/bench_core.sh --self-test
#
# Runs every core bench binary RUNS times (default 3), writes
# benchmarks/results/phase0_core_summary.json with the per-metric medians, and
# prints the summary followed by a BENCHMARK_RESULT marker.
#
# The Cargo target directory is ${CARGO_TARGET_DIR:-<repo>/target}. A relative
# CARGO_TARGET_DIR is resolved against the current directory, exactly as Cargo
# resolves it, and the same directory is used for the build and for every
# binary invocation.
#
# --json replaces the pretty summary and the marker on stdout with one compact,
# key-sorted JSON object: format_version, suite, status, runs, summary (the
# summary path relative to the repo when it is inside it), and scenes
# (scene -> metric medians, plus the checksum/count pins from the first run).
# The summary file is still written. The object carries no timestamp, so
# repeated runs over the same inputs are byte-identical.
#
# Strict CLI: at most one RUNS positional (a positive integer), at most one
# --json, no --json=VALUE, no unknown flags. Errors exit 2 with one bounded line
# on stderr; when --json was requested they also print one compact JSON error
# object on stdout.
#
# --self-test drives a throwaway copy of this script against fake cargo and bench
# executables in a temp directory. It checks the median math, absolute and
# relative CARGO_TARGET_DIR resolution, the JSON shape and determinism, failure
# propagation, and strict CLI rejection without running the real benchmarks or
# writing the repo's benchmarks/results. It prints
#   BENCH_CORE_JSON_SELFTEST cases=<n> status=ok
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/$(basename "${BASH_SOURCE[0]}")"
OUT_DIR="$ROOT/benchmarks/results"
SUMMARY="$OUT_DIR/phase0_core_summary.json"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

RUNS=3
RUNS_SET=0
JSON=0
SELF_TEST=0

# Hint for argument errors: --json was requested somewhere on the command line,
# so a strict-CLI failure still emits the machine-readable error object.
JSON_HINT=0
for arg in "$@"; do
	case "$arg" in
		--json|--json=*) JSON_HINT=1 ;;
	esac
done

# Bounded single-line text for stderr diagnostics.
bound_text() {
	local text="$1" limit="${2:-512}"
	text="${text//$'\n'/ }"
	text="${text//$'\r'/ }"
	if (( ${#text} > limit )); then
		text="${text:0:limit-3}..."
	fi
	printf '%s' "$text"
}

# One compact, bounded error object (no paths, no timestamps).
emit_error_json() {
	local code="$1" message="$2"
	JSON_CODE="$code" JSON_MESSAGE="$message" python3 - <<'PY'
import json
import os

message = " ".join(os.environ["JSON_MESSAGE"].split())
if len(message) > 512:
    message = message[:509] + "..."
print(json.dumps(
    {"status": "error", "code": os.environ["JSON_CODE"], "message": message},
    separators=(",", ":"),
))
PY
}

cli_error() {
	local message="$1"
	printf 'bench_core: %s\n' "$(bound_text "$message")" >&2
	if (( JSON_HINT )); then
		emit_error_json "invalid_arguments" "$message"
	fi
	exit 2
}

usage() {
	cat <<'EOF'
Usage: scripts/bench_core.sh [RUNS] [--json]
       scripts/bench_core.sh --self-test

Runs the core microbenchmarks RUNS times (default 3) and writes
benchmarks/results/phase0_core_summary.json. --json prints one compact JSON
summary on stdout instead of the pretty summary and BENCHMARK_RESULT marker.
--self-test checks the script itself with fake binaries (no real benchmarks).
EOF
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--json)
			if (( JSON )); then
				cli_error "duplicate argument: --json"
			fi
			JSON=1
			shift
			;;
		--json=*)
			cli_error "invalid argument: $1"
			;;
		--self-test)
			if (( SELF_TEST )); then
				cli_error "duplicate argument: --self-test"
			fi
			SELF_TEST=1
			shift
			;;
		--help|-h)
			usage
			exit 0
			;;
		--)
			cli_error "unknown argument: $1"
			;;
		-*)
			cli_error "unknown argument: $1"
			;;
		*)
			if (( RUNS_SET )); then
				cli_error "unexpected positional argument: $1"
			fi
			RUNS="$1"
			RUNS_SET=1
			shift
			;;
	esac
done

# Cargo semantics: a relative CARGO_TARGET_DIR is anchored at the current
# directory, not at the repository root.
resolve_target_dir() {
	local dir="${CARGO_TARGET_DIR:-$ROOT/target}"
	if [[ "$dir" != /* ]]; then
		dir="$PWD/$dir"
	fi
	printf '%s\n' "$dir"
}

# Inventory of the real results directory, used by --self-test to prove it
# never writes there.
results_snapshot() {
	if [[ -d "$ROOT/benchmarks/results" ]]; then
		(
			cd "$ROOT/benchmarks/results"
			find . -type f -printf '%p %s %T@\n' | LC_ALL=C sort
		)
	fi
}

self_test() {
	local dir="$TMP/selftest"
	local repo="$dir/repo"
	local bin="$dir/bin"
	local fake="$dir/fake"
	local log="$dir/calls.log"
	local state="$dir/state"
	local abs_target="$dir/target-abs"
	local out="$dir/out"
	local err="$dir/err"
	local summary="$repo/benchmarks/results/phase0_core_summary.json"
	local before after
	ST_CASES=0

	mkdir -p "$repo/scripts" "$bin" "$fake" "$state" "$dir/elsewhere"
	cp "$SCRIPT" "$repo/scripts/bench_core.sh"
	: > "$repo/Cargo.toml"
	: > "$log"
	before="$(results_snapshot)"

	st_fail() {
		local name="$1" reason="$2"
		echo "BENCH_CORE_JSON_SELFTEST case=$name status=fail reason=$(bound_text "$reason" 240)" >&2
		exit 1
	}

	st_pass() {
		ST_CASES=$((ST_CASES + 1))
	}

	# Fake cargo: record the invocation and succeed.
	cat > "$bin/cargo" <<'SH'
#!/usr/bin/env bash
printf 'cargo %s\n' "$*" >> "$FAKE_LOG"
exit 0
SH
	chmod +x "$bin/cargo"

	# Fake bench executables: record $0, count invocations per binary, and emit
	# fixed payloads. The third run repeats the first values, so a 3-run median
	# is the middle value (20) and not the min (10) or max (30).
	cat > "$fake/bench" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
name="$(basename "$0")"
printf 'bench %s %s\n' "$name" "$0" >> "$FAKE_LOG"
if [[ "${FAKE_FAIL:-}" == "$name" ]]; then
	echo "simulated $name failure" >&2
	exit 7
fi
state="$FAKE_STATE/$name.count"
n=0
if [[ -f "$state" ]]; then
	n="$(cat "$state")"
fi
n=$((n + 1))
printf '%s\n' "$n" > "$state"
case $(((n - 1) % 3)) in
	0) value=10 ;;
	1) value=30 ;;
	*) value=20 ;;
esac
case "$name" in
	townsmith-bench)
		printf '[{"scene":"checkerboard","median_mesh_ms":%s},{"scene":"hut","median_mesh_ms":%s}]\n' \
			"$value" "$((value + 1))"
		;;
	worldgen)
		printf '{"load_ms":%s,"reload_ms":%s,"edit_ms":%s}\n' \
			"$value" "$((value + 2))" "$((value + 3))"
		;;
	terrain)
		printf '{"median_mesh_ms":%s,"lod_2_median_ms":%s,"lod_4_median_ms":%s}\n' \
			"$value" "$((value + 4))" "$((value + 5))"
		;;
	cohort)
		printf '{"tick_ms_median":%s,"tick_ms_p95":%s}\n' "$value" "$((value + 6))"
		;;
	rooms)
		printf '{"detection_ms":%s}\n' "$value"
		;;
	city_layout)
		printf '{"tiers":[{"tier":"early","generate_ms_median":%s,"checksum":101},{"tier":"mid","generate_ms_median":%s,"checksum":102},{"tier":"late","generate_ms_median":%s,"checksum":103}]}\n' \
			"$value" "$((value + 1))" "$((value + 2))"
		;;
	agents)
		printf '{"tick_ms_median":%s,"tick_ms_p95":%s,"dense_tick_ms_median":%s,"dense_tick_ms_p95":%s}\n' \
			"$value" "$((value + 1))" "$((value + 2))" "$((value + 3))"
		;;
	volume)
		printf '{"median_mesh_ms":%s,"solid_voxels":1000,"quads":200,"checksum":777}\n' "$value"
		;;
	*)
		echo "unexpected fake binary: $name" >&2
		exit 9
		;;
esac
SH
	chmod +x "$fake/bench"

	install_fakes() {
		local release="$1" name
		mkdir -p "$release"
		for name in townsmith-bench worldgen terrain cohort rooms city_layout agents volume; do
			cp "$fake/bench" "$release/$name"
		done
	}

	reset_run() {
		rm -rf "$state"
		mkdir -p "$state"
		: > "$log"
		rm -f "$summary"
	}

	RUN_STATUS=0
	run_child() {
		local out_file="$1" err_file="$2" run_dir="$3" target="$4"
		shift 4
		local -a env_args
		if [[ -n "$target" ]]; then
			env_args=(CARGO_TARGET_DIR="$target")
		else
			# An empty target means "unset", even if this self-test itself runs
			# with CARGO_TARGET_DIR exported.
			env_args=(-u CARGO_TARGET_DIR)
		fi
		env_args+=(PATH="$bin:$PATH" FAKE_LOG="$log" FAKE_STATE="$state")
		set +e
		(
			cd "$run_dir"
			env "${env_args[@]}" bash "$repo/scripts/bench_core.sh" "$@"
		) >"$out_file" 2>"$err_file"
		RUN_STATUS=$?
		set -e
	}

	expect_status() {
		local name="$1" expected="$2"
		if [[ "$RUN_STATUS" != "$expected" ]]; then
			st_fail "$name" "expected exit $expected, got $RUN_STATUS"
		fi
	}

	# 1. Default output with an absolute CARGO_TARGET_DIR: build and binaries use
	#    the resolved directory and the summary holds the per-metric medians.
	install_fakes "$abs_target/release"
	reset_run
	run_child "$out" "$err" "$repo" "$abs_target" 3
	expect_status default_abs 0
	[[ -f "$summary" ]] || st_fail default_abs "summary not written"
	grep -qxF "BENCHMARK_RESULT $summary" "$out" ||
		st_fail default_abs "missing BENCHMARK_RESULT marker"
	grep -qF -- "--target-dir $abs_target" "$log" ||
		st_fail default_abs "build did not use the resolved target dir"
	grep -qxF "bench worldgen $abs_target/release/worldgen" "$log" ||
		st_fail default_abs "worldgen ran from the wrong directory"
	[[ "$(grep -c '^bench ' "$log")" == "24" ]] ||
		st_fail default_abs "expected 24 bench invocations"
	if ! python3 - "$summary" <<'PY'
import json
import sys

doc = json.load(open(sys.argv[1]))
assert doc["runs"] == 3, doc["runs"]
assert "generated_at" in doc
r = doc["results"]
assert r["mesh_checkerboard_ms"] == 20, r["mesh_checkerboard_ms"]
assert r["mesh_hut_ms"] == 21, r["mesh_hut_ms"]
assert r["worldgen_load_ms"] == 20, r["worldgen_load_ms"]
assert r["cohort_tick_ms"] == 20, r["cohort_tick_ms"]
assert r["city_late_ms"] == 22, r["city_late_ms"]
assert r["city_checksum"] == 103, r["city_checksum"]
assert r["volume_solid_voxels"] == 1000, r["volume_solid_voxels"]
assert r["volume_checksum"] == 777, r["volume_checksum"]
PY
	then
		st_fail default_abs "unexpected summary values"
	fi
	st_pass

	# 2. Unset CARGO_TARGET_DIR falls back to <repo>/target.
	install_fakes "$repo/target/release"
	reset_run
	run_child "$out" "$err" "$repo" "" 1
	expect_status default_target_dir 0
	grep -qF -- "--target-dir $repo/target" "$log" ||
		st_fail default_target_dir "default target dir not used"
	grep -qxF "bench rooms $repo/target/release/rooms" "$log" ||
		st_fail default_target_dir "rooms ran from the wrong directory"
	st_pass

	# 3. Relative CARGO_TARGET_DIR from the repo root.
	install_fakes "$repo/rel-target/release"
	reset_run
	run_child "$out" "$err" "$repo" "rel-target" 1
	expect_status relative_target 0
	grep -qF -- "--target-dir $repo/rel-target" "$log" ||
		st_fail relative_target "cargo target dir not resolved"
	grep -qxF "bench rooms $repo/rel-target/release/rooms" "$log" ||
		st_fail relative_target "rooms ran from the wrong directory"
	st_pass

	# 4. Relative CARGO_TARGET_DIR from another directory follows Cargo: it is
	#    anchored at the current directory, not at the repository root.
	install_fakes "$dir/elsewhere/rel-target/release"
	reset_run
	run_child "$out" "$err" "$dir/elsewhere" "rel-target" 1
	expect_status relative_cwd 0
	grep -qxF "bench volume $dir/elsewhere/rel-target/release/volume" "$log" ||
		st_fail relative_cwd "relative target dir is not resolved against the current directory"
	st_pass

	# 5. --json: one canonical compact object with the summary medians, still
	#    writing the summary file and suppressing the text marker.
	reset_run
	run_child "$out" "$err" "$repo" "$abs_target" 3 --json
	expect_status json_summary 0
	[[ ! -s "$err" ]] || st_fail json_summary "unexpected stderr"
	[[ "$(wc -l < "$out")" == "1" ]] || st_fail json_summary "expected one line"
	if ! python3 - "$out" <<'PY'
import json
import pathlib
import sys

raw = pathlib.Path(sys.argv[1]).read_bytes()
doc = json.loads(raw)
canonical = (json.dumps(doc, sort_keys=True, separators=(",", ":")) + "\n").encode()
assert raw == canonical, "not canonical compact sorted JSON"
assert set(doc) == {"format_version", "suite", "status", "runs", "summary", "scenes"}, sorted(doc)
assert doc["format_version"] == 1
assert doc["suite"] == "phase0_core"
assert doc["status"] == "ok"
assert doc["runs"] == 3
assert doc["summary"] == "benchmarks/results/phase0_core_summary.json", doc["summary"]
scenes = doc["scenes"]
assert set(scenes) == {"mesh", "worldgen", "terrain", "cohort", "rooms", "city_layout", "agents", "volume"}, sorted(scenes)
assert scenes["mesh"] == {"checkerboard_ms": 20, "hut_ms": 21}, scenes["mesh"]
assert scenes["worldgen"] == {"load_ms": 20, "reload_ms": 22, "edit_ms": 23}, scenes["worldgen"]
assert scenes["terrain"] == {"mesh_ms": 20, "lod_2_ms": 24, "lod_4_ms": 25}, scenes["terrain"]
assert scenes["cohort"] == {"tick_ms": 20, "tick_p95_ms": 26}, scenes["cohort"]
assert scenes["rooms"] == {"detection_ms": 20}, scenes["rooms"]
assert scenes["city_layout"] == {"early_ms": 20, "mid_ms": 21, "late_ms": 22, "late_checksum": 103}, scenes["city_layout"]
assert scenes["agents"] == {"tick_ms": 20, "tick_p95_ms": 21, "dense_tick_ms": 22, "dense_tick_p95_ms": 23}, scenes["agents"]
assert scenes["volume"] == {"mesh_ms": 20, "solid_voxels": 1000, "quads": 200, "checksum": 777}, scenes["volume"]
PY
	then
		st_fail json_summary "unexpected JSON document"
	fi
	[[ -f "$summary" ]] || st_fail json_summary "summary not written in json mode"
	if grep -q "BENCHMARK_RESULT" "$out"; then
		st_fail json_summary "text marker leaked into json mode"
	fi
	st_pass

	# 6. JSON output is deterministic across runs.
	cp "$out" "$dir/json-first"
	reset_run
	run_child "$out" "$err" "$repo" "$abs_target" 3 --json
	expect_status json_deterministic 0
	cmp -s "$dir/json-first" "$out" || st_fail json_deterministic "repeated json output changed"
	st_pass

	# 7. An even run count averages the two middle values (median of 10, 30).
	reset_run
	run_child "$out" "$err" "$repo" "$abs_target" 2 --json
	expect_status json_even_runs 0
	if ! python3 - "$out" <<'PY'
import json
import sys

doc = json.load(open(sys.argv[1]))
assert doc["runs"] == 2
value = doc["scenes"]["mesh"]["checkerboard_ms"]
assert value == 20, value
assert isinstance(value, float), value
PY
	then
		st_fail json_even_runs "even run count did not average the middle values"
	fi
	st_pass

	# 8. A failing bench binary propagates its exit status and no summary is
	#    written.
	reset_run
	export FAKE_FAIL=agents
	run_child "$out" "$err" "$repo" "$abs_target" 1
	unset FAKE_FAIL
	expect_status failure_propagation 7
	grep -q "simulated agents failure" "$err" ||
		st_fail failure_propagation "missing failure stderr"
	[[ ! -e "$summary" ]] || st_fail failure_propagation "summary written after a failure"
	st_pass

	# 9. Strict CLI: exit 2, bounded stderr, no command run, no summary. When
	#    --json was requested, one bounded JSON error object on stdout.
	strict_error() {
		local name="$1" expect_json="$2"
		shift 2
		reset_run
		run_child "$out" "$err" "$repo" "$abs_target" "$@"
		expect_status "$name" 2
		[[ -s "$err" ]] || st_fail "$name" "missing stderr"
		(( $(wc -c < "$err") < 1024 )) || st_fail "$name" "stderr is not bounded"
		[[ ! -s "$log" ]] || st_fail "$name" "ran a command after a CLI error"
		[[ ! -e "$summary" ]] || st_fail "$name" "wrote a summary after a CLI error"
		if [[ "$expect_json" == "1" ]]; then
			if ! python3 - "$out" <<'PY'
import json
import pathlib
import sys

raw = pathlib.Path(sys.argv[1]).read_bytes()
doc = json.loads(raw)
assert raw == (json.dumps(doc, separators=(",", ":")) + "\n").encode(), raw
assert doc["status"] == "error", doc
assert doc["code"] == "invalid_arguments", doc
assert len(doc["message"]) <= 512, len(doc["message"])
PY
			then
				st_fail "$name" "expected one bounded json error object"
			fi
		else
			[[ ! -s "$out" ]] || st_fail "$name" "unexpected stdout"
		fi
		st_pass
	}

	strict_error zero_runs 0 0
	strict_error text_runs 0 abc
	strict_error duplicate_json 1 --json --json
	strict_error json_value 1 --json=1
	strict_error unknown_flag 0 --bogus
	strict_error extra_positional 0 1 2
	strict_error json_zero_runs 1 --json 0

	# 10. The real results directory was never touched.
	after="$(results_snapshot)"
	[[ "$before" == "$after" ]] || st_fail repo_results_untouched "benchmarks/results changed"
	st_pass

	echo "BENCH_CORE_JSON_SELFTEST cases=$ST_CASES status=ok"
}

if (( SELF_TEST )); then
	if (( RUNS_SET )); then
		cli_error "--self-test does not accept a RUNS argument"
	fi
	if (( JSON )); then
		cli_error "--self-test cannot be combined with --json"
	fi
	self_test
	exit 0
fi

if [[ ! "$RUNS" =~ ^[0-9]+$ ]] || (( RUNS < 1 )); then
	cli_error "RUNS must be a positive integer: $RUNS"
fi

TARGET_DIR="$(resolve_target_dir)"
BENCH_BIN="$TARGET_DIR/release"
mkdir -p "$OUT_DIR"

cargo build --manifest-path "$ROOT/Cargo.toml" --release -p townsmith-bench --bins \
	--target-dir "$TARGET_DIR" >/dev/null

for run in $(seq 1 "$RUNS"); do
	"$BENCH_BIN/townsmith-bench" 100 > "$TMP/mesh_$run.json"
	"$BENCH_BIN/worldgen" > "$TMP/worldgen_$run.json"
	"$BENCH_BIN/terrain" > "$TMP/terrain_$run.json"
	"$BENCH_BIN/cohort" > "$TMP/cohort_$run.json"
	"$BENCH_BIN/rooms" > "$TMP/rooms_$run.json"
	"$BENCH_BIN/city_layout" > "$TMP/city_layout_$run.json"
	"$BENCH_BIN/agents" > "$TMP/agents_$run.json"
	"$BENCH_BIN/volume" > "$TMP/volume_$run.json"
done

python3 - "$TMP" "$SUMMARY" "$RUNS" "$JSON" "$ROOT" <<'PY'
import json
import pathlib
import statistics
import sys
from datetime import datetime, timezone

tmp = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])
runs = int(sys.argv[3])
json_mode = sys.argv[4] == "1"
root = pathlib.Path(sys.argv[5])

def read(name, key, run):
    return json.loads((tmp / f"{name}_{run}.json").read_text())[key]

def mesh_value(scene, key, run):
    data = json.loads((tmp / f"mesh_{run}.json").read_text())
    row = next(item for item in data if item["scene"] == scene)
    return row[key]

def median(name, key):
    return statistics.median(read(name, key, run) for run in range(1, runs + 1))

def city_tier(tier, key, run):
    data = json.loads((tmp / f"city_layout_{run}.json").read_text())
    row = next(item for item in data["tiers"] if item["tier"] == tier)
    return row[key]

def median_city(tier, key):
    return statistics.median(city_tier(tier, key, run) for run in range(1, runs + 1))

def median_mesh(scene, key):
    return statistics.median(mesh_value(scene, key, run) for run in range(1, runs + 1))

result = {
    "format_version": 1,
    "suite": "phase0_core",
    "generated_at": datetime.now(timezone.utc).isoformat(),
    "runs": runs,
    "results": {
        "mesh_checkerboard_ms": median_mesh("checkerboard", "median_mesh_ms"),
        "mesh_hut_ms": median_mesh("hut", "median_mesh_ms"),
        "worldgen_load_ms": median("worldgen", "load_ms"),
        "worldgen_reload_ms": median("worldgen", "reload_ms"),
        "worldgen_edit_ms": median("worldgen", "edit_ms"),
        "terrain_mesh_ms": median("terrain", "median_mesh_ms"),
        "terrain_lod_2_ms": median("terrain", "lod_2_median_ms"),
        "terrain_lod_4_ms": median("terrain", "lod_4_median_ms"),
        "cohort_tick_ms": median("cohort", "tick_ms_median"),
        "cohort_tick_p95_ms": median("cohort", "tick_ms_p95"),
        "rooms_detection_ms": median("rooms", "detection_ms"),
        "city_early_ms": median_city("early", "generate_ms_median"),
        "city_mid_ms": median_city("mid", "generate_ms_median"),
        "city_late_ms": median_city("late", "generate_ms_median"),
        "city_checksum": city_tier("late", "checksum", 1),
        "active_tick_ms": median("agents", "tick_ms_median"),
        "active_tick_p95_ms": median("agents", "tick_ms_p95"),
        "active_dense_tick_ms": median("agents", "dense_tick_ms_median"),
        "active_dense_tick_p95_ms": median("agents", "dense_tick_ms_p95"),
        "volume_mesh_ms": median("volume", "median_mesh_ms"),
        "volume_solid_voxels": read("volume", "solid_voxels", 1),
        "volume_quads": read("volume", "quads", 1),
        "volume_checksum": read("volume", "checksum", 1),
    },
}

out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(json.dumps(result, indent=2) + "\n")

if json_mode:
    r = result["results"]
    scenes = {
        "mesh": {
            "checkerboard_ms": r["mesh_checkerboard_ms"],
            "hut_ms": r["mesh_hut_ms"],
        },
        "worldgen": {
            "load_ms": r["worldgen_load_ms"],
            "reload_ms": r["worldgen_reload_ms"],
            "edit_ms": r["worldgen_edit_ms"],
        },
        "terrain": {
            "mesh_ms": r["terrain_mesh_ms"],
            "lod_2_ms": r["terrain_lod_2_ms"],
            "lod_4_ms": r["terrain_lod_4_ms"],
        },
        "cohort": {
            "tick_ms": r["cohort_tick_ms"],
            "tick_p95_ms": r["cohort_tick_p95_ms"],
        },
        "rooms": {
            "detection_ms": r["rooms_detection_ms"],
        },
        "city_layout": {
            "early_ms": r["city_early_ms"],
            "mid_ms": r["city_mid_ms"],
            "late_ms": r["city_late_ms"],
            "late_checksum": r["city_checksum"],
        },
        "agents": {
            "tick_ms": r["active_tick_ms"],
            "tick_p95_ms": r["active_tick_p95_ms"],
            "dense_tick_ms": r["active_dense_tick_ms"],
            "dense_tick_p95_ms": r["active_dense_tick_p95_ms"],
        },
        "volume": {
            "mesh_ms": r["volume_mesh_ms"],
            "solid_voxels": r["volume_solid_voxels"],
            "quads": r["volume_quads"],
            "checksum": r["volume_checksum"],
        },
    }
    try:
        summary = str(out.relative_to(root))
    except ValueError:
        summary = str(out)
    payload = {
        "format_version": 1,
        "suite": "phase0_core",
        "status": "ok",
        "runs": runs,
        "summary": summary,
        "scenes": scenes,
    }
    print(json.dumps(payload, sort_keys=True, separators=(",", ":")))
else:
    print(json.dumps(result, indent=2))
    print(f"BENCHMARK_RESULT {out}")
PY
