---
title: Benchmarks
project: Townsmith
status: proposed
updated: 2026-12-26
tags:
  - townsmith
  - performance
  - benchmark
  - qa
---

# 15 — Benchmarks

> [!decision] D-020 — Deterministic benchmark mode
> Phase 0 terrain/city scenes are generated from a fixed seed and layout checksum rather than a savegame; the same determinism rules apply. Later city scenes load fixed saves.
>
> Every benchmark run applies the **same settings**, moves the camera along a **fixed route**, and records the **same metrics**. Results are shown to the player and exported as JSON for developers. No two runs should differ because of input, camera, time of day, or random events.

## 1. Why this exists

Performance is a feature, not a post-launch cleanup task.

- The 1M+ target needs **measurement**, not guesses.
- Optimization needs **comparable runs** across patches, hardware, drivers, and settings.
- Players need a **sense of how the game should run** in the early, mid, and late game on their machine.
- CI needs a **regression alarm** when a change makes the city slower.
- Streaming, LOD, and cohort simulation need scene-specific stress tests.

A benchmark run is not a synthetic fly-through of an empty map. It is a representative save, a representative camera path, and a representative simulation load.

> [!info] Phase 0 microbenchmark and harness v0
> `./scripts/bench_core.sh` runs the core microbenchmarks three times and writes `benchmarks/results/phase0_core_summary.json`: chunk meshing, worldgen/streaming/edit deltas, terrain meshing, and the 1M-cohort tick.
>
> It honors `CARGO_TARGET_DIR` (absolute, or relative to the current directory as Cargo resolves it) for both the build and the binary invocations instead of assuming `<repo>/target`. `--json` replaces the pretty summary and `BENCHMARK_RESULT` marker on stdout with one compact, key-sorted object (`format_version`, `suite`, `status`, `runs`, `summary`, `scenes`); the summary file is still written, and the object carries no timestamp so repeated runs are byte-identical. Strict CLI parsing rejects zero/non-numeric `RUNS`, extra positionals, `--json=VALUE`, duplicate `--json`, and unknown flags with exit 2 and bounded errors. `--self-test` drives a throwaway copy against fake cargo/bench binaries, checking the median math, absolute/relative target-dir resolution, the JSON shape and determinism, failure propagation, and strict flags; it prints `BENCH_CORE_JSON_SELFTEST cases=<n> status=ok` without running the real benchmarks or writing `benchmarks/results`.
>
> `GODOT=/path/to/godot ./scripts/bench_godot.sh` runs the deterministic `phase0_flyover_v1` route three times and writes `benchmarks/results/godot_phase0_summary.json`. For city scenes, set `CITY_TIER=early|mid|late` and pass a `phase0_city_*.json` route; see [[23 - City Rendering Benchmark]]. Pass a third argument to use another route, e.g. `benchmarks/routes/phase0_streaming_flyover.json` for the multi-chunk streaming route; its summary is written to `benchmarks/results/godot_phase0_streaming_flyover_summary.json`. The summary includes `chunks_loaded_min/median/max`, `chunks_ready_median`, `chunks_pending_median`, per-run `commit_checksums`, and `commit_order_stable` (diagnostic on the moving route; use the staged smoke for determinism). It builds the terrain scene, moves the camera by elapsed time, records frame times, hitches, and 1% lows. It currently runs headless when no display is available; those frame times validate the route/JSON path but are **not** representative of rendering performance. Use a display and the target machine for real numbers. Record the streaming counters with the result.
>
> **Staged chunk commit order.** Finished chunk meshes wait in a ready map keyed by chunk coord; each frame commits at most `COMMIT_BUDGET` (4) chunks in a fixed priority order — nearest Chebyshev ring first, then `(squared distance, coord.x, coord.z)`. This removes completion-order reordering from the commit policy, but the free-flight route is **not fully deterministic**: the camera crosses ring boundaries on frame boundaries, so completion timing can still change which coords are ready when the center moves. `commit_order_stable` in the free-flight summary is therefore expected to be `false` and is diagnostic, not a gate. The staged `smoke_stream_order.sh` gates determinism with a fixed center per stage and `commit_barrier`. The summary still exports a 32-bit FNV-1a checksum over the ordered commit sequence (`commit_checksum`) plus `commit_count`.
>
> `GODOT=/path/to/godot ./scripts/smoke_stream_order.sh` is the headless determinism gate. It stages the camera through chunk centers `(0,0) → (1,0) → (2,0) → (1,0)`, drains the queue and worker pool at each stage (`commit_barrier`), runs the staged route twice, and fails unless both runs have an identical full commit sequence, checksum, commit count, and final `chunks_loaded`. It prints `STREAM_ORDER_SMOKE status=ok stream_order=ok checksum=… commits=… loaded=…`. A developer-machine headless run gives `checksum=ea5bc6f9 commits=59 loaded=30 stages=4`.
>
> **Deterministic smoke timeouts (audit F-071).** Neither smoke waits on wall time for its result. `stream_order_smoke.gd` bounds each stage by a **12,000-frame** budget; its 90 s wall-clock deadline is a liveness backstop only (a wedged worker thread) and stays under the wrapper's 120 s per-run `timeout` so the script reports `liveness_timeout` / `frame_budget_exceeded` itself. `main.gd --smoke` (the `smoke_godot.sh` streaming check) uses the same shape: 12,000 frames for the first 3 × 3 chunk ring with a 45 s backstop under that wrapper's 60 s timeout. Both loops await `process_frame`; neither sleeps or spins.

> [!info] Godot route runner JSON summary (`bench_godot.sh --json`)
> `GODOT=/path/to/godot ./scripts/bench_godot.sh [RUNS] [DURATION] [ROUTE] --json` prints exactly one compact, key-sorted JSON object on stdout instead of the pretty summary; default text output and the summary-file write are unchanged: `{"duration":<s>,"medians":{...},"per_run":[{...}],"route":"<route basename>","runs":<n>,"status":"ok"}`. `medians` carries the same aggregated metrics as the text summary's `results` (frame metrics, streaming counters, commit checksums/counts, and city/voxel timings when the route provides them); `per_run` has one entry per run in order with `run`, `chunks_loaded`, `results`, `streaming`, `city`, and `voxel_instances`. Godot's own output is suppressed or left on stderr, and the object contains no timestamps or absolute paths, so repeated runs on the same inputs are byte-identical. A failed Godot run keeps the existing stderr line, prints `{"code":"godot_failed","error":"...","run":<n>,"runs":<n>,"status":"error"}`, and exits with Godot's status. Usage errors (non-numeric/zero `RUNS` or `DURATION`, missing route, extra positionals, duplicate `--json`, `--json=VALUE`, unknown flags) exit 2 with a bounded stderr message, plus `{"code":"bench_godot.usage","error":"...","status":"error"}` when an exact `--json` was supplied. `./scripts/bench_godot.sh --self-test` runs deterministic cases against a fake Godot in a temp directory (odd/even median math, canonical/deterministic JSON, failure propagation, missing route, strict flags), writes nothing under `benchmarks/results`, and prints `BENCH_GODOT_JSON_SELFTEST cases=<n> status=ok`.

> [!info] Player-facing benchmark screen (report + live run)
> `godot --path godot res://bench_screen.tscn` opens `godot/bench_screen.tscn`. It reads the existing `benchmarks/results/godot_phase0_city_{early,mid,late}_summary.json` files and shows three scene cards (median FPS, 1% low, hitches, sample count), a per-scene and overall rating, recommended settings, and a combined JSON export. The export defaults to `user://benchmark_report.json`; pass `--output PATH` to override it. Ratings use median-FPS thresholds: **excellent ≥60**, **good ≥45**, **playable ≥30**, **low <30**. The overall rating is the worst scene rating, not an average.
>
> **Report and live-run screen.** By default it reads the existing Early/Mid/Late summaries and falls back to embedded deterministic fixtures with an "Embedded fixture" label. `--run` (or the **Run Early / Mid / Late** button) executes the existing `benchmark.tscn` scenes sequentially with the matching route, 30 s duration and 3 s warm-up (`--duration`/`--warmup` override), then refreshes each card and the export. Live runs require a display; the headless smoke only checks command assembly, result loading, rating, and export. It is not the 1M/3060 gate. Run `./scripts/smoke_bench_screen.sh` and `./scripts/smoke_bench_live.sh`.
>
> Headless structural check (no display needed): `GODOT=/path/to/godot ./scripts/smoke_bench_screen.sh`. It prints `BENCH_SCREEN status=ok scenes=3 rating=...`, `BENCH_SCREEN_GATE render=... cohort=...`, and `BENCH_SCREEN_GATE_EVAL render=... cohort=...`; the smoke covers missing, present/pass, present/fail, python-only fallback, and no-interpreter gate fixtures.

> [!info] Minimum-spec frame probe (evidence capture, not a gate)
> `./scripts/frame_probe.sh` runs an existing benchmark route and records average FPS plus p50/p95/p99 frame time for a fixed route, with the hardware fields release evidence needs. Defaults: `benchmarks/routes/phase0_city_late.json`, 60 measured seconds, 3 runs. It writes a JSON report and a sibling Markdown summary; `--out` selects the JSON path (default `benchmarks/results/frame_probe/frame_probe_<utc>.json`, which remains gitignored).
>
> ```bash
> ./scripts/frame_probe.sh --route benchmarks/routes/phase0_city_late.json \
>   --seconds 60 --runs 3 --out benchmarks/results/frame_probe/late.json
> ```
>
> - **Windowed when possible.** A run uses the normal windowed display driver when `DISPLAY` or `WAYLAND_DISPLAY` is set, and goes headless otherwise (or with `--headless`). Headless reports set `"headless": true`, `"representative": false`, and a `null` resolution; they validate the route and report path but are **not** rendering evidence.
> - **Recorded fields.** Per-run and median `fps_avg`, `fps_min`, `fps_low_1pct`, `frametime_ms_p50/p95/p99`, hitch counts, frames, route id and SHA-256, config, engine, and the build commit plus dirty flag. CPU comes from `/proc/cpuinfo`, GPU/driver from `nvidia-smi` then `lspci`, OS/kernel from `/etc/os-release` and `uname`, and the adapter/window from Godot. **Missing values are `null`; nothing is inferred or invented.**
> - **Marker.** `FRAME_PROBE status=ok fps=<n> p95_ms=<n> mode=headless|windowed runs=<n> report=<path>`.
> - **Smoke.** `./scripts/smoke_frame_probe.sh` runs `--smoke` (3 s, one run, headless), validates the JSON shape and positive frame-time fields, and prints `FRAME_PROBE_SMOKE status=ok fps=... p95_ms=...`.
> - **Not a gate.** It does not alter `benchmark.gd`, routes, or any threshold. A real minimum-spec result still requires the actual minimum-spec machine and a display; a developer-machine or headless run is only harness evidence. See [[101 - Phase 8 Release Readiness]] §2.
> - **Regression compare.** `./scripts/frame_gate.sh --baseline <recorded.json>` runs the probe and compares it with `scripts/frame_compare.py`: average FPS may drop at most `--tolerance` percent (default 5) and p95 frame time may rise at most the same. Route id and display mode must match; headless reports are rejected unless `--allow-headless` is explicit. `--reuse <candidate.json>` compares a recorded run without re-running the probe. `FRAME_COMPARE status=ok baseline=… candidate=… fps_delta_pct=… p95_delta_pct=… tolerance=…`, then `FRAME_GATE status=ok …`; a regression prints `FRAME_COMPARE status=error reason=fps_regression|p95_regression` and exits 1.
> - **Comparator smoke.** `./scripts/smoke_frame_gate.sh` needs no GPU: it runs the comparator self-test (`FRAME_COMPARE_SELFTEST cases=8`) plus a synthetic pass and regression (`FRAME_GATE_SMOKE status=ok pass=1 fail=1`).

> [!info] Frame-probe JSON output (`frame_probe.sh --json`)
> `./scripts/frame_probe.sh --json [options]` prints exactly one compact, key-sorted JSON object on stdout instead of the final marker (the marker moves to stderr; the JSON report and Markdown summary are still written): `{"duration":<s>,"per_run":[{...}],"results":{...},"route":"<route basename>","runs":<n>,"status":"ok"}`. `results` carries the same median/min values as the text results table (`fps_avg`, `fps_min`, `fps_low_1pct`, `frametime_ms_p50/p95/p99`, `hitches_16ms/33ms`, `frames`), and `per_run` has one entry per run with its FPS, 1% low, p50/p95/p99/min/max frame times, and frames. No timestamps or absolute paths are included. Strict parsing rejects duplicate `--json`, `--json=VALUE`, unknown flags, and extra positionals with one bounded stderr line and exit 2 (plus a bounded `{"code":"frame_probe.usage","error":"...","status":"error"}` object when an exact `--json` was supplied). `./scripts/frame_probe.sh --self-test` runs deterministic cases against a fake Godot in a temp directory (text and JSON runs, median math, repeated-run determinism, malformed sample, Godot failure, missing Godot, strict flags) without launching real Godot or writing the repository, and prints `FRAME_PROBE_JSON_SELFTEST cases=<n> status=ok`.

> [!info] Frame-gate JSON output (`frame_gate.sh --json`)
> `./scripts/frame_gate.sh --baseline <recorded.json> [--reuse <candidate.json>] --json` prints exactly one compact, key-sorted JSON object on stdout instead of the text markers; probe and comparator output moves to stderr, and the default text output is unchanged. The object is `{"checks":[...],"duration":<s>,"metrics":{...},"route":"<route basename>","runs":<n>,"status":"pass|fail|insufficient"}`:
> - `checks` lists every check the gate evaluated, in order, as `{"id":"headless|route|mode|fps|p95","status":"pass|fail","threshold":...,"value":...}`. The gate stops at the first incomparable check (headless/route/mode) but evaluates both metric checks when the reports are comparable.
> - `metrics` carries `baseline_fps`, `candidate_fps`, `baseline_p95_ms`, `candidate_p95_ms`, `fps_delta_pct`, `p95_delta_pct`, and `tolerance_pct`, or `{}` when nothing was compared.
> - `route` is a base name, never a path; `runs`/`duration` come from the candidate report's config when it records them, else from `--runs`/`--seconds`. No timestamps or absolute paths are included.
> - Exit codes are unchanged: 0 pass, 1 regression/incomparable, 2 missing or unreadable report. Strict CLI parsing rejects duplicate `--json`, `--json=VALUE`, unknown flags, and extra positionals with a bounded stderr line and exit 2 (plus `{"code":"frame_gate.usage","error":"...","status":"error"}` on stdout when `--json` was supplied).
> - **Self-test.** `./scripts/frame_gate.sh --self-test` runs the comparator self-test plus deterministic JSON cases over frame-probe fixtures and a fake Godot (pass, fail, insufficient data, the probe path, and strict flags) without launching real Godot or writing `benchmarks/results`; it prints `FRAME_GATE_JSON_SELFTEST cases=<n> status=ok`.

> [!info] Phase 3 traffic microbenchmark
> `cargo run --release -p townsmith-bench --bin traffic` builds a deterministic 64 × 64 road grid (128 roads, 4,096 nodes, 8,064 edges, 129,024 m). On the current developer machine: graph build ~1.9 ms, 1,000 pair queries ~449 ms, 1,000 flow queries ~4.8 ms, and 64 goal fields ~60 ms. The JSON also reports `congestion` (v0, checksum `f66838cce3f64c57`, same-run ~1.49 s for 1,000 flows) and `congestion_aware` (4 iterations, 1,000 re-routes each, ~10.44 s, 7,680 edges, average/peak factor 1.013/1.059, checksum `e9b4f02ae50e4ba7`); bounds and tests are in [[56 - Traffic]] §2/§6. This is a microbenchmark, not the 1M/60 FPS gate.

> [!info] WAN jitter simulation
> `cargo run --release -p townsmith-bench --bin net_jitter` simulates one-way latency, jitter, and per-direction loss for the authoritative command/reply path and reports delivery, goodput, RTT p50/p95/p99, and retransmits. It is deterministic per `--seed` (`--smoke` pins 100% delivery) and opens no socket; real WAN numbers remain external evidence. Default/high-loss observed rows, model assumptions, and D-021/D-038 implications are in [[90 - Network Jitter Benchmarks]].

> [!info] Streaming-scale data harness
> `cargo run --release -p townsmith-bench --bin streaming_scale` models 100 km² of terrain through a bounded near/mid/far resident set and LOD meshing, plus a deterministic layer of up to 250,000 compact 8-byte building records (2 MB for the full grid; only resident chunks materialise, peak 297,992 B). Current run: 525 chunks visited, 775 generated, 225 peak resident, ~281 MB peak mesh bytes, 325,434,992 B peak total resident bytes, 286–297 ms mean generate, 14–17 ms mean mesh, 0.03 ms mean building lookup, 12.49 s total, terrain checksum `4dfb48204244e377`, building checksum `0703a5d4d5baa31c`. `--buildings 0` keeps the terrain checksum and drops the layer. It reports `status=capped` when the per-step generation budget skips chunks. `--smoke` pins the 25-chunk/25,000-building fixtures and also enforces per-step `total_resident_bytes == resident_bytes + building_bytes`, the final `building_entries - building_evictions == resident_buildings` balance, and the derivable `building_bytes_peak == resident_buildings_peak × 8` identity. Building records are fixture data — no meshes, LOD, or render path. Data harness only; not the render gate. See [[68 - Metropolis Gate]] §7.9.1.

> [!info] 1M cohort gate harness (`cohort_1m_v1`)
> `cargo run --release -p townsmith-bench --bin cohort_1m -- --runs 3` runs the docs/68 headless scene: 10,000 cohorts × 100 citizens across 128 districts, 2,000 active agents (1,000 sparse / 1,000 dense), 10 warm-up ticks, and 3,600 measured 1 Hz ticks, then prints one gate-schema JSON. The 3-run checksum is `bb42539220e4c6a6`; the smoke (`--smoke`, 1,000 cohorts / 100,000 citizens / 60 ticks, twice) pins `0386e0be4d0b7f9b`. Measured on a Ryzen 9 7950X: tick p99 3.5638 ms, cohort p99 0.2839 ms, agent p99 3.3255 ms, 4.42 MiB peak RSS. The evaluator reports `insufficient` because save, pathfinding, traffic, and network fields are absent; this is cohort + agent CPU evidence only, not the render gate. See [[68 - Metropolis Gate]] §7.11.

> [!info] Metropolis gate evaluator
> `./scripts/check_metropolis_gate.py --result PATH` evaluates a recorded `late_metropolis_v1` or `cohort_1m_v1` JSON against the docs/68 thresholds and prints `METROPOLIS_GATE status=pass|fail|insufficient`. `./scripts/check_metropolis_gate.sh` uses a canonical result file unless it is `status=insufficient` or unreadable, then prefers a complete timestamped `<scene>_*.json` result and fails closed when none is usable. It never renders or measures; a result missing provenance is `insufficient`, and `--require-hardware` fails a non-8c/16t/RTX 3060-12GB run. `--self-test` covers 14 evaluator cases; the wrapper's `--self-test` covers result selection. See [[68 - Metropolis Gate]] §8.4. The benchmark screen's read-only reference gate card shows the same verdict (§7).

> [!info] Settlement store scale harness (`settlements`)
> `cargo run --release -p townsmith-bench --bin settlements -- --smoke` runs a deterministic 200-player / 50-settlement / 8-member fixture twice and pins the player checksum `0xb3d8892898370243`, store checksum `0x3fb7fc64a225def9`, and `save_bytes=28093`. The default run requests 10,000/10,000/64 but the D-033 caps are **256 players**, **1,000 settlements**, and **64 members**, so it reports the effective 256/1,000/64 sizes with `capped: true` rather than pretending the larger shape exists. On a Ryzen 9 7950X the capped 3-run median (64,000 members) was: register 0.73 ms, found 5.78 ms, invite 17.06 ms, tax 0.28 ms, rename 3.70 ms, transfer 1.05 ms, checksum 7.13 ms, serialize 1.34 ms, parse+validate 5.59 ms; save 2,162,454 bytes. It exercises registration, founding, inventory, tax, rename, transfer, checksum, and in-memory JSON round-trip with byte-identical re-save; no temp files or wall-clock data. This is data-scale evidence for D-033, not a render, network, or 1M gate.
>
> The same binary adds a read-side `settlement_list_1000` phase: 1,000 settlements, 800 owned with 64 members each (51,200 member records), full list copy, JSON, checksum, and a client-side 4×256 page walk. `--smoke` pins the list/store checksum `0x34d0aa1756256e95`, JSON bytes `1_733_035`, and JSON checksum `0x34d0aa1756256e95`. On the same machine a 1-run release sample was list copy 0.38 ms, JSON 1.47 ms, checksum 3.55 ms, paged 0.14 ms. Core has no cursor API yet, so the page walk is a bench-side projection over the full slice and does not measure a server query; this is a data-scale microbenchmark, not the 1M gate.

> [!info] Content-registry parser microbenchmark (`content_registry`) — non-gating
> `cargo run --release -p townsmith-bench --bin content_registry` measures the D-042 parser and selection contract at the 256-entry cap. The deterministic fixture is 128 mods + 128 resource packs across 16 shared namespace groups, canonical `blake3:<64 hex>` checksums, **32,412 B** of JSON (well under the 1 MiB cap), FNV-1a-64 checksum `0x705267e42c8f0ff3`. One run measures 1,000 iterations each of `parse_content_registry_manifest`, `implicit_ids`, `select` over a fixed 64-ID subset (65 with implicit `base`), and `provides` over 256 exact-ID + 256 namespace queries. A developer-machine release sample: parse 52.7 µs, implicit_ids 4.9 µs, select 16.6 µs, provides 225.9 µs per iteration (512 calls). `--smoke` runs 50 iterations, rebuilds the fixture twice, and pins the manifest bytes/checksum and the entry, kind, selection, and provides counts; `--iterations N` overrides the count. The stable summary line holds only deterministic fixture identity — timings are printed separately and vary between runs. This is a CPU-only microbenchmark for the proposed D-042 contract: no server wiring, file I/O, network, or render path, and **not** a gate.

> [!info] Metropolis gate result assembler
> `./scripts/assemble_gate_result.sh --cohort ... --save ... --streaming ... --out benchmarks/results/gate/late_metropolis_v1.json` composes recorded 1M harness JSON into the `late_metropolis_v1` schema and prints `GATE_RESULT_ASSEMBLE ... status=insufficient|complete`. Render fields (FPS, frame times, VRAM, draw calls, triangles) come only from `--render`; without one they stay `null` and the status is `insufficient`. `provenance.fields` records the source path for every value, `thresholds` copies docs/68 unchanged, and the JSON/checksum are deterministic. `status=complete` additionally requires the docs/68 §5.5 run shape (`duration_s`, `warmup_s`, `runs`, `headless` on the selected route) and the evaluator scene `late_metropolis_v1` on the documented gate route `late_flyover_v1`. A multi-route summary contributes only that route; wrapper-level metric/result/route/shape keys are discarded, and a dev `late_*` route or a wrapper with no gate route stays `insufficient` with `render.route` in `missing`. Writing a non-complete artifact under `benchmarks/results/gate/` warns: the shell evaluator ignores an insufficient canonical file and prefers a complete timestamped result, then fails closed if there is none. Hardware is copied as recorded, never relabelled as the reference rig. `--self-test` covers 23 cases (all-present, missing/partial/multi-route render, bad JSON/schema, wrong scene, no inputs, provenance, round-trip, CLI marker, missing shape fields, no gate route, malformed routes, non-gate late route, evaluator pass, and JSON success/determinism/argument-error/bad-input). `--json --out PATH` prints one compact summary instead of the marker (`{"gate_status":...,"inputs":[...],"out":"<base name>","status":"ok"}`), with strict arguments and bounded stderr diagnostics on error; without `--json` the text output is unchanged. This is evidence assembly, not a pass; see [[68 - Metropolis Gate]] §8.4.

> [!info] Runtime-content build benchmark (`runtime_content`) — non-gating
> `cargo run --release -p townsmith-bench --bin runtime_content` synthesizes 1,000 packs × 6 definitions in memory (materials, props, rooms, recipes, buildings, tech), builds a `core_city::runtime_content::RuntimeContent` over an empty base, hashes the canonical documents checksum, and samples 1,000 typed lookups. It reports the median build time, lookups/s, and checksum. On a Ryzen 9 7950X two release runs gave build 4.6–5.4 ms, 5.1–6.8M lookups/s, 6,000 definitions, `checksum=185db6afd4b877057643efef5ecc1449b38ef81edf67721a2b4d534f699285f0`. `--smoke` (16 packs / 96 definitions) pins `checksum=9d2cfc0d0cf0199d067f1422a31c4af1249fb46d42057a8a0c28bc19ef9962df`; `--packs`, `--defs-per-pack`, and `--runs` resize and repeat. Core data-path benchmark only: no server, network, world, scripts, or Godot, and **not** the render gate.

> [!info] Content-document merge benchmark (`content_merge`) — non-gating
> `cargo run --release -p townsmith-bench --bin content_merge` generates 1,000 synthetic packs (4 files each: `mod.json`, `materials.json`, `props.json`, `rooms.json`; two unique definitions per kind) under `$TMPDIR`, discovers them, and runs `core_city::content_merge::merge_content_documents` 3 times. It reports the median discovery, merge (document parse and load-order resolution included), and per-run total in ms, plus an FNV-1a checksum over the merged `(kind, id)` order. On a Ryzen 9 7950X two release runs gave discover 102.7–108.3 ms, merge 119.4–122.4 ms, total 221.6–230.7 ms, 6,000 definitions, `checksum=13e558a47a54a68d`. `--smoke` (50 packs / 300 definitions) pins `checksum=721bb1eee52c0b89`; `--packs N` resizes and `--keep` leaves the fixtures. Core data-path benchmark only: no server, network, applied world, scripts, or Godot, and **not** the render gate. See §Measured baselines.

> [!info] Content-definition listing benchmark (`content_definitions`) — non-gating
> `cargo run --release -p townsmith-bench --bin content_definitions` synthesizes 1,000 packs × 6 definitions in memory (6,000 resolved definitions across materials, props, rooms, recipes, buildings, tech), builds a `core_city::runtime_content::RuntimeContent`, and measures a canonical full listing serialized to compact JSON plus five bounded paged walks mirroring the read-surface listing contract: `all_default` (page size 50), `all_max` (page size 200), `kind_default` (kind `recipes`, page size 50), `namespace_max` (namespace prefix `pack00`, page size 200), and `kind_namespace_default` (kind `buildings` + namespace `pack00`, page size 50), all with exclusive `<kind>:<id>` cursors. Paged walks are checked against the sorted full-list order checksum, entry counts, and expected page counts; parity is reported as `parity=1`. Timings are medians of machine-local wall-clock samples and are **not** a CI threshold. On a Ryzen 9 7950X three release runs gave `full_listing` 39.8–48.8 ms, `all_default` 39.6–43.6 ms, `all_max` 23.8–30.3 ms, `kind_default` 3.63–3.86 ms, `namespace_max` 2.33–2.65 ms, and `kind_namespace_default` 0.36–0.44 ms, with deterministic `listing_bytes=2117260`, `listing_checksum=0xbe0925b3362f7ebf`, `order_checksum=0xfc2599f613548979`, and `documents_checksum=blake3:f26bdad4fbfcc685f5d781800c08c829c3c50a9042aa710067ce5e255fedcc44`. `--smoke` (16 packs / 96 definitions, one run, page size 50) pins `listing_bytes=34116`, `listing_checksum=0x74537c437852bc24`, `order_checksum=0x574b095acdb553f9`, `documents_checksum=blake3:de887c0805db5ae2d090c98cd8848aa7d193bcd83fcdab17d21e4a9ac0050b7e`, and the paged all-default bytes/checksum; `--packs`, `--defs-per-pack`, `--page-size`, and `--runs` resize. Strict CLI rejects unknown/duplicate/missing flags and invalid bounds with exit 2. CPU-only read-side projection over public core helpers: no server, network, filesystem I/O, world application, or Godot, and **not** the render gate. See §Content definition listing.

> [!info] Industrial balance probe
> `cargo run --release -p townsmith-bench --bin industrial` builds a 20,000-resident Industrial city and runs 30 days at two tax policies. Current result: default 8/4 bankrupt in ~2.3 days at −175,385/day; 20/4 ends +2,288,306 at +64,615/day. Notional construction cost is 195M against 600k of available financing. See [[72 - Industrial Balance]].

> [!info] Player-registry microbenchmark (`players`) — non-gating
> `cargo run --release -p townsmith-bench --bin players -- --smoke` measures the D-033 `PlayerRegistry` at its 256-player cap with a deterministic fixture: names `player-000`…`player-255`, ids 1…256, fixed seed. Each iteration registers all 256 names, repeats 256 case-varied registrations that must be rejected as duplicate names, copies the `players()` slice, runs 256 exact + 256 case-insensitive `find_by_display_name` hits and 256 misses, computes the registry checksum, and walks a 4 × 64 page projection by id. `--smoke` builds the fixture twice, requires identical name sets and registry checksums, and pins the name-set checksum `0xf6e7c3625f24883f` and registry checksum `0x488bdf830fd501ee`; `--iterations N` overrides the default 100 (smoke 10). A developer-machine release sample at 100 iterations: register ~2.6 µs/call, list copy ~2.6 µs, find ~3.0 µs/query, checksum ~13.8 µs, page lookup ~32 ns, ~3.65 ms per full iteration. The stable summary line and `workload_checksum` (`0xcc5289976cc8a197`) hold only deterministic fixture/workload identity — timings are printed separately and vary between runs. CPU-only: no server, file I/O, network, or render path, and **not** a gate.

> [!info] Voxel-edit batch microbenchmark (`voxel_edits`) — non-gating
> `cargo run --release -p townsmith-bench --bin voxel_edits -- --batches 256 --edits 1024` measures the D-038 append path ([[79 - Voxel Edit Sync]] §3–§6) on one placed blueprint: a synthetic 3.2 m cube (`bounds=[32,32,32]` = 32,768 cells at 10 cm), a fixed seed `0x564f58454c454449`, and a dependency-free SplitMix64 generator. Each batch is a deterministic pseudo-random set of **distinct** cells (bounds, material, duplicate checks all run inside `apply_batch`); the log grows until `MAX_EDIT_LOG`, so the default 256 × 1,024 = **262,144 edits** lands exactly on the cap (`--batches` beyond capacity is clamped and reported as `capped`). Output is a 3-run median in the usual `VOXEL_EDITS_BENCH {json}` marker: `edits`, `batches`, `median_ms`, `edits_per_second`, `revision`, `checksum`, `len`.
>
> Measured on `x86_64`, AMD Ryzen 9 7950X (16C/32T): full run **median 3.13 ms**, min 3.12 ms, max 3.51 ms, batch p50 0.012 ms, **~83.8M edits/s**, `revision=256`, `len=262144`, `checksum=0x11028267db516cf7`. `--smoke` (16 × 64 = 1,024 edits) runs in ~0.012 ms with `checksum=0xa1ed3507a4bd5678`; both checksums are deterministic fixture pins. `--edits` is clamped to `MAX_EDITS_PER_BATCH` (1,024); unknown options and non-integer values exit non-zero with `VOXEL_EDITS_BENCH status=error`. Timing is output only — no assertion depends on wall time. CPU-only microbenchmark (no package I/O, server, or render path), **not** the 1M gate.

> [!info] Job-assignment index microbenchmark
> `cargo run --release -p townsmith-bench --bin jobs` assigns 2,000 residents across 1,000 homes and 1,000 workplaces (1,000,000 possible pairs) and checks the indexed result against a brute-force scan. On the current developer machine the indexed tick is **~1.77 ms** versus **~47.1 ms** for the scan (**~26.6×**), with an exact match. This is a microbenchmark, not the 1M-city gate; see [[51 - Jobs and Wages]].

> [!info] UI theme build microbenchmark (`ui_theme`) — guard, not gate
> `GODOT=/path/to/godot ./scripts/bench_ui_theme.sh` runs `godot/ui_theme_bench.tscn` headless: after 5 warm-up calls it times 50 calls each of `UiTheme.build()` (dark), `build_light()`, and `build_high_contrast()` with `Time.get_ticks_usec()` and prints the integer medians:
>
> ```text
> UI_THEME_BENCH dark_us_median=241 light_us_median=236 hc_us_median=236 status=ok
> ```
>
> On the Ryzen 9 7950X reference desktop a full Theme build is ~0.23–0.24 ms, so building all three modes takes under 1 ms. The scene asserts each median against a soft 5,000 µs ceiling (`BUDGET_US`) and exits non-zero above it; the ceiling is ~20× the measured cost, deliberately generous so CI variance does not flake. It is a **guard against an order-of-magnitude regression, not a gate**, and it is not wired into `scripts/check.sh`.
>
> The apply path was audited before adding any cache: `UiTheme._ready()` builds once, `apply_mode()` rebuilds only when the Settings row actually changes the mode (`main_menu.gd::_apply_theme_mode` compares `Design.mode()` first), and `_refresh_pack_theme()` builds only when pack colours changed. No per-frame or per-refresh rebuild exists, so a per-mode Theme cache would add staleness risk (pack fonts capture and restore the root Theme instance) for no measurable gain. Medians vary run to run; only the marker shape and the `status=ok` budget verdict are asserted.

For a full Phase 0 target run on a desktop:

```bash
GODOT=/path/to/godot ./scripts/bench_phase0.sh
```

Baseline results live in `benchmarks/baselines/`. The current developer RTX 4080 baseline is `rtx4080_1080p_gl_compatibility.json`; it is a box-city sanity check, not the target 3060-class result. It used 3 × 5 s routes, so its 1% lows and hitch counts are indicative only.

`REPORT_ONLY=1` aggregates existing summaries without running Godot or needing a display. `GODOT_TIMEOUT` overrides the per-run timeout (default `WARMUP + DURATION + 120` seconds).

It runs the core suite three times and the streaming plus Early/Mid/Late city routes three times each at 30 s (overridable with `RUNS`, `DURATION`, and `WARMUP`), captures best-effort CPU/GPU/OS metadata, and writes `benchmarks/results/phase0_target_<timestamp>.json`. The benchmark forces a 1920×1080 window, disables vsync, and records the actual window/vsync/refresh settings. `ALLOW_HEADLESS=1` runs the same structure without a display but does not produce representative FPS.

## 2. Goals and non-goals

### Goals

- **Deterministic:** same save, settings, content, route, seed, time, and weather.
- **Comparable:** results include hardware, driver, game version, content hash, route hash, and settings hash.
- **Player-facing:** a simple Benchmark screen with early/mid/late scenes and understandable results.
- **Developer-facing:** a CLI/headless runner for CI, baselines, and regression checks.
- **Safe:** the benchmark uses a copy of the save and never modifies the player's city.
- **Mod-aware:** base content by default; modded benchmarks are clearly marked and not comparable.
- **Low overhead:** recording must not materially change the frame time it measures.

### Non-goals

- Competitive scoring or anti-cheat for benchmark results.
- Cloud upload or public leaderboards at launch (opt-in sharing is a later feature).
- Benchmarking multiplayer network conditions.
- Benchmarking every possible city layout. Three scenes plus optional stress scenes are enough.

## 3. Benchmark scenes

The game ships with three fixed benchmark saves, plus an optional stress scene.

| Scene | Population | Area | Buildings | Primary stress | Client target |
|---|---:|---:|---:|---|---:|
| **Early Settlement** | 500–1,000 | ~1 km² | 30–50 | World streaming, vegetation, small simulation, first-person detail | 60 FPS / 1080p |
| **Mid City** | ~100,000 | 10–25 km² | ~25,000 | City rendering, traffic, utilities, district aggregation | 60 FPS / 1080p |
| **Late Metropolis** | 1,000,000+ | 50–100 km² | 250,000 | LOD/impostors, cohorts, streaming, dense skyline | **~30 FPS / 1080p on RTX 3060-class** |
| **Stress (optional)** | 1M+ | 100 km² | 250k+ | Max settings, fast camera, worst-case streaming | Informational |

- Scenes are **fixed saves** committed as benchmark fixtures, not generated at run time. A generated scene can drift when worldgen changes; a fixed save is the reference.
- Each scene represents a plausible state, not a player's actual city:
  - **Early:** a wood-age settlement with a lumber camp, farm, hunting lodge, forest, river, and a few roads.
  - **Mid:** a masonry/industrial city with districts, traffic, utilities, a rail line, and mixed housing.
  - **Late:** a modern/information metropolis with high-rises, transit, industry, pollution, and dense LOD.
- Each scene includes **active construction sites** at different phases (early: 1–3, mid: 5–10, late: 10–20) so scaffolding, crews, material piles, and partial buildings are part of the performance picture.
- Base content only by default. Modded scenes are allowed but marked; their results are not comparable to base benchmarks.
- Each scene records its **save hash**, **content hash**, and **worldgen version**.

> [!question] Q-073 — Scene definitions
> Are three scenes (Early/Mid/Late) enough at launch, or do we also need dedicated scenes for day/night, winter, rain, and heavy traffic?

## 4. Camera routes

Each scene has one or more **fixed camera routes**. A route is a sequence of waypoints with position, look-at target, FOV, speed, and easing.

- **Flyover route:** starts at the outskirts, moves through the dense center, rises to a skyline view, passes over industry/water, and returns.
- **Street-level route:** drops to eye level, follows a sidewalk/road, passes traffic and crowds, and rises back to the skyline.
- **Phase 0 terrain routes:** `phase0_flyover.json` covers one 256 m chunk; `phase0_streaming_flyover.json` crosses three chunks and exercises LOD 1/2/4 streaming.
- **Phase 0 city routes:** `phase0_city_early.json` (600 m / 200 buildings), `phase0_city_mid.json` (3 km / 10k), `phase0_city_late.json` (8 km / 100k). City runs include MultiMesh build/layout/buffer times and city stats.
- **Phase 0 voxel route:** `phase0_voxel_instances.json` renders 200 greedy-meshed 10 cm huts. Run with `VOXEL_INSTANCES=200`; see [[24 - Voxel Instance Benchmark]].
- **Duration:** 90–180 seconds of measured movement, plus 10–15 seconds of warm-up (not measured).
- **Frame-rate independent:** the camera advances by fixed time, not by frame count. A 30 FPS run and a 60 FPS run see the same views.
- **Deterministic:** no user input, no random camera shake, no dynamic events unless pre-scripted.
- **Route hash** is recorded in the result; changing the route invalidates comparisons.
- **Degenerate and vertical waypoints (audit F-037):** all four route consumers (`benchmark.gd`, `slice_benchmark.gd`, `metropolis_gate.gd`, `metropolis_voxel_gate.gd`) place the camera through the shared `godot/bench_route.gd::apply_pose(camera, pos, look)`. A sample whose position equals its look-at target is skipped after a one-time warning (the camera keeps its previous pose), and a near-vertical forward axis swaps the up vector to `Vector3.FORWARD` at the same 89° cut as `mayor_camera.gd`. Without this the default `phase0_flyover.json` waypoint `[128, 60, 128] → [128, 30, 128]` is exactly vertical and floods `look_at` errors. Verified headless: `res://benchmark.tscn -- --duration 2 --warmup 0` completes with 263 frames, exit 0, and no `look_at`, up-vector, or degenerate-pose diagnostic.

> [!tip] Route playback in the benchmark screen
> The player-facing benchmark screen (`res://bench_screen.tscn`) can play any route in a small SubViewport preview without running a measurement: focus a route row and press **Play**, then **Pause/Stop/Reset** (Space/Esc/R, pad A/B/X). Playback validates the route first (missing file, malformed JSON, bad schema, non-increasing `t`) and refuses it by name; it never writes a result, changes a report, or touches the gate. Marker: `BENCH_PLAYBACK status=ok checks=<n> play=1 stop=1 reset=1 corrupt=1 noresult=1 pad=1 i18n=1` from `scripts/smoke_bench_screen.sh`.

Example route format:

```json
{
  "id": "late_flyover_v1",
  "duration_seconds": 120,
  "warmup_seconds": 15,
  "waypoints": [
    { "t": 0.0, "position": [0, 80, 0], "look_at": [0, 0, 0], "fov": 70 },
    { "t": 0.25, "position": [400, 120, 200], "look_at": [400, 0, 200], "fov": 65 },
    { "t": 0.5, "position": [800, 60, 600], "look_at": [800, 10, 600], "fov": 60 },
    { "t": 0.75, "position": [1200, 20, 900], "look_at": [1200, 5, 900], "fov": 75 },
    { "t": 1.0, "position": [1600, 150, 1200], "look_at": [1600, 0, 1200], "fov": 70 }
  ]
}
```

A route should cover:

1. Streaming from empty space into dense content.
2. A dense skyline view with many LOD/impostor buildings.
3. A street-level view with agents, vehicles, and shadows.
4. Water/vegetation/terrain, if the scene has them.
5. A return to a wide view so the average is not dominated by one shot.

## 5. Determinism rules

A benchmark result is only meaningful if another run can reproduce it.

| Rule | Why |
|---|---|
| Load the same save hash | City content must be identical |
| Same game version + content hash | Mechanics and assets must match |
| Same mod set, or base-only | Mods change rendering and simulation |
| Same route hash | Camera views must match |
| Same settings hash | Resolution, shadows, LOD, upscaling, etc. |
| Fixed seed, time of day, season, weather | Avoid random variation |
| Disable vsync and frame cap | Measure the frame time, not the cap |
| Disable dynamic resolution/upscaling unless it is the tested preset | Keep the comparison honest |
| Fixed simulation speed | Same number of ticks per camera second |
| Warm-up before measuring | Shader compilation and chunk loading must not count |
| Load a copy of the save | Never touch the player's city |
| Median of 3 runs | Thermal/boost variance is real |
| Record CPU/GPU/driver/OS | Results are hardware-specific |

- **Standard preset:** a fixed, documented settings profile for comparable results.
- **Current settings:** runs at the player's actual settings for a personal result; marked as non-comparable.
- **Variance:** if the three runs differ by more than ~5% in average FPS, show a warning; the machine may be thermal-throttling or background-loaded.
- **Overhead:** the benchmark recorder must add <2% frame-time overhead. Sample once per frame; avoid per-frame JSON writes.

## 6. Metrics

### Player-facing

- Average FPS.
- Minimum FPS.
- **1% low** and **0.1% low** (frame-time percentiles).
- Frame-time graph over the run.
- Hitch count (>16 ms, >33 ms, >50 ms).
- Bottleneck: CPU, GPU, streaming, or mixed.
- Scene rating: Excellent / Good / Playable / Low.
- Recommended settings for the scene on this machine.

### Developer-facing

| Metric | Why |
|---|---|
| Frame time avg / median / p95 / p99 / max | Distribution, not just average |
| 1% low / 0.1% low | Stutter and consistency |
| CPU frame time | Main-thread and job-system cost |
| GPU frame time (where available) | Rendering cost |
| Draw calls | Batching/instancing health |
| Triangles | LOD and meshing health |
| Visible chunks / buildings / agents | Scene load |
| Active construction sites / crew agents | Construction rendering and simulation cost |
| VRAM / RAM | Memory pressure |
| Chunk streaming hits/misses/stalls | Open-world streaming |
| Hitch count by threshold | Perceived smoothness |
| Simulation tick time | Cohort/building/agent cost |
| Economy tick time | 1M-scale economy cost |
| Server tick time (headless) | Dedicated-server performance |
| Benchmark overhead | Trust in the numbers |

> [!note] The F3 developer HUD is not benchmark evidence
> `godot/perf_hud.gd` is an opt-in, 4 Hz convenience readout (FPS, 1 s frame avg/max, process RSS, draw calls, visible chunks, agents, day/tick). It is off by default and drawn as a hidden CanvasLayer when off, so benchmark captures and render checksums are unchanged; `--perf-hud` is the explicit opt-in for a captured run. A reading from it is a quick sanity check, not a substitute for the fixed benchmark scenes, routes, 3-run medians, and recorded results in this document. See [[102 - Settings and Accessibility]].

### Result JSON (draft)

```json
{
  "format_version": 1,
  "scene": "late_metropolis",
  "scene_hash": "blake3:...",
  "route": "late_flyover_v1",
  "route_hash": "blake3:...",
  "settings": "standard_1080p_high",
  "settings_hash": "blake3:...",
  "game_version": "0.1.0",
  "content_hash": "blake3:...",
  "mods": [],
  "hardware": {
    "cpu": "8-core/16-thread",
    "gpu": "RTX 3060 12 GB",
    "ram_gb": 32,
    "os": "Linux",
    "driver": "..."
  },
  "results": {
    "fps_avg": 31.4,
    "fps_min": 21.0,
    "low_1pct": 24.8,
    "low_0_1pct": 18.2,
    "frametime_ms_avg": 31.8,
    "frametime_ms_p95": 42.1,
    "frametime_ms_p99": 55.0,
    "hitches_16ms": 124,
    "hitches_33ms": 31,
    "hitches_50ms": 8,
    "draw_calls_avg": 1840,
    "triangles_avg": 7600000,
    "vram_mb_peak": 9800,
    "ram_mb_peak": 12400,
    "sim_tick_ms_avg": 8.1,
    "economy_tick_ms_avg": 9.4
  },
  "rating": "playable",
  "bottleneck": "gpu"
}
```

## 7. Player-facing experience

### Entry point

- Main menu → **Benchmark**.
- Also available from Settings → Performance → “Run benchmark.”

### Flow

1. Choose a scene: **Early Settlement**, **Mid City**, **Late Metropolis**, or **Stress**.
2. Choose a route: **Flyover** or **Street-level**.
3. Choose settings: **Standard benchmark preset** (comparable) or **My current settings** (personal).
4. Read the warning: the run takes ~2–3 minutes, do not alt-tab, close background apps for best results.
5. Run. The camera moves automatically; input is disabled except Cancel.
6. Results screen: FPS graph, 1%/0.1% lows, hitches, bottleneck, rating, and recommended settings.
7. Optionally save/export the result as JSON or a shareable code (later).

### Ratings

| Rating | Meaning |
|---|---|
| **Excellent** | Above the target for this scene/hardware tier |
| **Good** | At or near the target |
| **Playable** | Below target but consistent; lower settings recommended |
| **Low** | Significantly below target; the scene may be uncomfortable |

- Ratings are scene-specific. A machine can be “Excellent” at Early and “Heavy” at Late.
- Do not collapse the three scenes into one misleading “score.”
- Recommended settings should be concrete: resolution scale, shadow quality, LOD distance, crowd/agent density, anti-aliasing.

### “How should it run?”

The results screen can show a small table:

| Scene | Your result | Target | Verdict |
|---|---:|---:|---|
| Early Settlement | 74 FPS | 60 | Excellent |
| Mid City | 61 FPS | 60 | Good |
| Late Metropolis | 27 FPS | 30 | Playable |

This is the player-facing version of the benchmark: a clear expectation for the early, mid, and late game.

> [!info] Report-only scaffold now draws frame-time graphs (2026-11-23)
> `godot/bench_screen.tscn` implements the **report/rating/export** part against existing Early/Mid/Late summaries: three scene cards, median FPS, 1% low, hitches, sample count, a frame-time graph per card, an overall worst-scene rating, recommended resolution scale plus shadow/LOD presets, and `--output` JSON export. Each graph draws a ms axis with 16.7/33.3 ms reference lines and p95/p99 markers. Raw per-run frame arrays are used and labelled `summary` when a summary carries them (`frametimes_ms`, `frame_times_ms`, `frames_ms`, or `samples_ms`); the committed summaries keep only medians, so their cards draw a deterministic curve from p50/p95/p99/max labelled `aggregated`, and missing summaries use the embedded fixtures labelled `fixture`. `--run` refreshes the graphs after each live scene, and the export adds `frame_graph: {source, samples, p50_ms, p95_ms, p99_ms, max_ms, axis, reference_ms}` per scene. Still open: player-chosen scene/route/preset, 1% low and 0.1% low graphs, and writing raw per-frame arrays in the normal summary. The scaffold is not the gate and does not replace a target-machine run.

> [!info] Read-only reference gate card (2026-11-23)
> The same screen carries a **Reference gate** card for the two recorded 1M gate scenes: `late_metropolis_v1` (render) and `cohort_1m_v1` (headless). It looks for `benchmarks/results/gate/<scene>.json` and, when a file exists, runs `scripts/check_metropolis_gate.py --result <abs path>` and displays the evaluator's own final line. Thresholds live only in the evaluator; the card never duplicates, re-derives, or relaxes them, and it cannot turn a result into a gate pass.
>
> - `missing` — no recorded file. The evaluation is `insufficient` with reason `no_recorded_file`.
> - `insufficient` — a file exists but the evaluator cannot judge it: incomplete provenance, unreadable JSON, or no Python/evaluator available. The reason is shown.
> - `fail` / `pass` — the evaluator's verdict for a complete recorded file, copied verbatim.
>
> The card is **report-only**: it does not run C1/C2, verify the rig, or replace a reference-hardware run and the signed gate report ([[68 - Metropolis Gate]] §8.4, §10.2). `--gate-dir PATH` points it at another directory, which is how `./scripts/smoke_bench_screen.sh` exercises missing, present/pass, present/fail, python-only fallback, and no-interpreter fixtures and asserts `BENCH_SCREEN_GATE_EVAL render=… cohort=…`. The exported `reference_gate` block carries `state`, `recorded`, `key_metric`, `evaluation`, and a warning note; the committed result directory stays gitignored except for its README.
>
> Recorded gate results are **optional and not committed** — the screen and evaluator must work with none present. The evaluator and the card are **strictly read-only**: they never write a result, edit a report, or relax a threshold. A card `pass` describes only the recorded file; it cannot convert an F1–F4 fallback ([[68 - Metropolis Gate]] §9) into a gate pass.

## 8. Developer and CI mode

### CLI

```bash
townsmith-bench \
  --scene benchmarks/scenes/late.tsave \
  --route benchmarks/routes/late_flyover_v1.json \
  --settings benchmarks/settings/standard_1080p_high.json \
  --repeat 3 \
  --out benchmarks/results/late_$(date +%F).json
```

### Headless server

```bash
townsmith-bench --server \
  --scene benchmarks/scenes/late.tsave \
  --duration 300 \
  --out benchmarks/results/late_server.json
```

- The server benchmark measures cohort ticks, building aggregates, economy, pathfinding, memory, and save/load.
- No GPU or rendering; it is a pure simulation benchmark.

#### Concurrent chat load smoke

```bash
cargo run --release -p townsmith-server -- --load-smoke --clients 4 --messages 4
```

The in-process smoke starts the real concurrent listener on an ephemeral loopback port, connects `N` clients, completes hello, sends `M` unique chat lines per client below the 48-message burst, and drains live pushes plus `chat_since` catch-up until every expected message and push is seen. Counts and checksum are deterministic (defaults: 8 clients × 16 messages → 128 messages / 112 pushes per client); `elapsed_ms` is advisory and not pinned. Example: `SERVER_LOAD status=ok clients=4 messages_sent=16 messages_received=16 pushes_expected=48 pushes_received=48 queue_capacity=256 tick=0 checksum=b0cc4bdba67f99d5`.

This is **non-gating** and does not replace a network benchmark. The 64-line chat retention cap means the run relies on live pushes plus catch-up; it is not a full-log recovery test. The listener's stress matrix in `crates/server/src/listen/stress.rs` remains the deterministic correctness gate.

#### Authoritative placement smoke (D-032)

```bash
cargo run --release -p townsmith-server -- --placement-smoke
```

The in-process smoke creates a tiny valid `.tsbp` in a temporary content-addressed library, configures a two-policy registry, and drives one world through an accepted placement, an exact idempotent repeat, a policy denial, an overlap, insufficient funds, save, and reload. It requires no socket, display, or pre-existing save.

Marker:

```text
SERVER_PLACEMENT placed=1 duplicate=1 policy=1 funds=1 overlap=1 save=1 reload=1 checksum=<hex> status=ok
```

Pin the seven booleans and the 16-hex checksum `d26569ec3dc6b464`. The checksum is root-independent: the authoritative placement record stores the content-addressed reference `tsbp:blake3:<hex>`, not the resolved library path, so two runs in different temp library roots report the same hex. The save JSON and wire message contain no `/tmp`, `/media`, or library-root path.

The bridge-side portable-save pin is tracked in [[42 - World Placement Bridge]] (`WORLD_LIBRARY ... checksum=31cc92cee8fc7624`). It moved from `08c0f111ef5e72d6` when `world_save_with_library` began stamping `blueprint_ref` on the saved records. The same test slice pins the legacy placement JSON/checksum `c552e58d3d060904` and the FNV-1a hash of the full plain world JSON `ba0281614bbf8304`; the legacy plain `world_save` JSON and checksum are unchanged.

D-034 content identity leaves those base-only pins unchanged: a save with no live pack keeps outer `format_version: 1`, writes no `content` member, and is byte-identical. The content-bound one-house fixture (example pack `ad4c645869a411ed`, merged registry `330a538d07805b50`, outer v2) pins FNV-1a `1c74187ca20ce289` in the `godot_ext` identity tests. That pin covers whole-file bytes only; placement records and the placement checksum are identical to the same v1 records.

#### 3D client placement smoke (D-032)

```bash
GODOT=/path/to/godot ./scripts/smoke_mp_placement.sh
```

The smoke writes a visible `local:client_smoke_house` fixture (32 × 16 × 32 voxels in a 3.2 m volume) into a temporary content-addressed library with `townsmith-server --placement-fixture <abs-dir>`, starts a fresh `--listen PORT --sessions 1 --role mayor --blueprint-library` server per run, and runs `godot/mp_world_client.tscn --smoke --place-hash <hash> --place-x 32 --place-z 32` twice. Each run must print:

```text
SERVER_PLACEMENT_FIXTURE hash=blake3:<64 hex> status=ok
MP_PLACEMENT status=ok id=1 hash=blake3:<64 hex> placement_checksum=<16 hex> world_checksum=<16 hex> center=32.0,32.0 footprint=3.2,3.2 tick=7
MP_WORLD_CLIENT_DONE status=ok session=session-<16 hex> tick=7 frames_sent=11 frames_received=13
```

The pinned placement results are `placement_checksum=b93c2d35e4408a21` and `world_checksum=98b682969cf93fd7`; the server must report `SERVER_LISTEN status=ok sessions=1 commands=11` and exit. The two runs must produce identical placement/done lines and checksums, the client output must contain no `/tmp` or `/media` path, and the final line is:

```text
MP_PLACEMENT_SMOKE status=ok runs=2 id=1 placement_checksum=b93c2d35e4408a21 world_checksum=98b682969cf93fd7 commands=11
```

This is a debug client integration, not a placement UI, prediction/upload path, benchmark, or the 1M render gate. It does not change the server or protocol; the pre-existing `--placement-smoke` pin stays `d26569ec3dc6b464`, and the default `smoke_mp_world_client.sh` flow stays ten commands/twelve responses with unchanged markers.

Server pins that must stay exact for this slice:

- city-loop matrix mid: city checksum `623f39c61b71b68a`, treasury checksum `1c213cc40278a13b`;
- campaign clock (`--campaign-days --days 30`): city checksum `015eb7cee1357bf4`, treasury checksum `343447b8b960a0b0`;
- `SERVER_PROTOCOL`, `SERVER_AUTHORITY`, `SERVER_ROLES`, `SERVER_INTEREST`, `SERVER_TIME_VOTE`, `SERVER_RESUME`, and `SERVER_SAVE` marker checksums do not move from the protocol version bump; the `hello`/`welcome` payloads carry protocol version `1`.

### CI

- Run the Phase 0 matrix through `.github/workflows/phase0-benchmark.yml` on the **self-hosted Linux runner first** (`self-hosted`, `Linux`, `X64`). It is the machine with the display/GPU used for real frame-time measurements. The workflow is manually dispatched, accepts runs/duration/headless inputs, and uploads the combined `phase0_target_*.json` plus route summaries as artifacts.
- Runner prerequisites: Rust, Python 3, Godot via the `GODOT` repository variable (or on PATH), and a usable display via `PHASE0_DISPLAY` (defaults to `:0`). Use `allow_headless` only for structural checks; it unsets `DISPLAY`/`WAYLAND_DISPLAY` so Godot uses its headless driver.
- Keep GitHub-hosted runners for correctness CI; use the self-hosted runner for display-backed performance runs.
- The workflow is `workflow_dispatch`-only so fork PRs cannot reach the host-level runner. Treat the runner as trusted infrastructure: dedicated low-privilege user, no repository write token, ephemeral runner preferred.
- The results artifact is only complete when every route succeeds; a missing `phase0_target_*.json` fails the upload step. Report-only aggregation is intentionally not exposed in the workflow because checkout cleans the ignored results directory.
- Run the benchmark suite on a fixed runner (or a small hardware matrix).
- Compare against `benchmarks/baselines/<scene>/<hardware>.json`.
- Fail the build if:
  - Average FPS drops more than 5%.
  - 1% low drops more than 8%.
  - Hitches increase beyond a threshold.
  - Simulation tick exceeds its budget.
- Store JSON, CSV, screenshots, and logs as CI artifacts.
- Nightly run with longer routes and more repetitions.

### Benchmark comparator (CI v0)

`scripts/compare_bench.py` compares a committed baseline with a fresh result. It is Python 3 stdlib only and needs no Godot or Rust build. A thin wrapper, `scripts/bench_compare.sh`, runs the default city-loop comparison with no arguments.

```bash
# Committed city-loop matrix vs a fresh bench_city_loop.sh result
./scripts/bench_city_loop.sh
./scripts/compare_bench.py \
  --baseline benchmarks/baselines/phase3_city_loop.json \
  --candidate benchmarks/results/phase3_city_loop_matrix.json

# Same comparison, shorter
./scripts/bench_compare.sh
```

- **Exact:** strings, booleans, nulls, and `checksum` / `*_checksum` fields.
- **Numeric:** within 5% by default (`--tolerance PCT`), with an absolute fallback near zero (`--abs-tolerance VALUE`).
- **Shape:** missing/extra keys, list lengths, and nesting are failures. Lists of result objects are matched by `scenario`, `degraded`, `tier`, or a similar identity key, so reordering is not a regression.
- **Profiles:** `phase3_city_loop*`, `phase3_industrial_balance`, `phase0_core_summary`, `metropolis_data_1m`, `placements`, and `godot_phase0*` require their expected metrics; unknown JSON compares generically.
- **Volatile provenance:** `generated_at`, `git_commit`, `git_dirty`, hostnames, and run ids are ignored. Add paths with `--ignore hardware.display_server`; force extra exact keys with `--checksum-key population_checksum`.
- **Output:** one `MISMATCH ...` line per difference and a final `BENCH_COMPARE pairs=N checks=... mismatches=... status=ok|failed`. Exit status is non-zero on a mismatch.
- **JSON output:** `--json` replaces the text lines with one deterministic compact, key-sorted JSON object on stdout; the text output and exit codes are unchanged when `--json` is absent. See the JSON schema below.
- **Self-test:** `./scripts/compare_bench.py --self-test` writes fixtures under the system temp directory and prints `BENCH_COMPARE_SELFTEST cases=... status=ok`. The self-test covers comparison cases plus JSON pass/fail/input-error/usage-error exit codes, deterministic ordering, and unchanged text mode.

The city-loop profile treats top-level `format_version`, `suite`, `seed`, `scene`, `days`, and `step_seconds` as optional. The committed baseline and the `--matrix` runner split the same metadata differently; the per-scenario records are still required and compared. Godot summaries compare the `route` field by file name so a different checkout directory is not a false regression; route ids in a route matrix still compare exactly.

Godot summary comparison (save a known-good summary as the baseline first; the committed `rtx4080_1080p_gl_compatibility.json` is a route matrix, not a single summary):

```bash
GODOT=/path/to/godot CITY_TIER=late ./scripts/bench_godot.sh 3 5 benchmarks/routes/phase0_city_late.json

./scripts/compare_bench.py \
  --baseline benchmarks/baselines/godot_phase0_city_late_summary.json \
  --candidate benchmarks/results/godot_phase0_city_late_summary.json \
  --tolerance 5
```

Multiple pairs are supported with `--pair` or by repeating `--baseline`/`--candidate`:

```bash
./scripts/compare_bench.py \
  --pair benchmarks/baselines/phase3_city_loop.json benchmarks/results/phase3_city_loop_matrix.json \
  --pair benchmarks/baselines/phase3_industrial_balance.json benchmarks/results/phase3_industrial_balance.json
```

The comparator is intentionally **not** wired into `scripts/check.sh`: result files are local and optional, and a missing result must not fail correctness CI. Call it explicitly from the benchmark workflow after a run.

#### JSON report (`--json`)

```bash
./scripts/compare_bench.py --json \
  --baseline benchmarks/baselines/phase3_city_loop.json \
  --candidate benchmarks/results/phase3_city_loop_matrix.json

# The wrapper forwards flags unchanged.
./scripts/bench_compare.sh --json
```

`--json` emits exactly one compact (`separators=(",",":")`), key-sorted JSON object per run and suppresses all `BENCH_COMPARE*` text lines. Output contains no timestamps or paths beyond the baseline/candidate arguments, so repeated runs on the same inputs are byte-identical. Per-pair `details` preserve input pair order; mismatch message lists are sorted, so output does not depend on JSON object key order inside the input files.

```json
{
  "checks": 18,
  "details": [
    {
      "baseline": "benchmarks/baselines/phase3_city_loop.json",
      "candidate": "benchmarks/results/phase3_city_loop_matrix.json",
      "checks": 18,
      "mismatch_count": 0,
      "mismatches": [],
      "profile": "city_loop",
      "status": "ok"
    }
  ],
  "mismatches": 0,
  "pairs": 1,
  "status": "ok"
}
```

- **Fields:** top-level `status` (`ok`, `failed`, or `error` for a usage error), `pairs`, `checks`, `mismatches` (total mismatch messages), and `details` in command-line order. Each detail has `baseline`, `candidate`, `profile` (`generic` when no named profile applies, `null` for an input error), `checks`, `mismatches` (sorted messages), `mismatch_count`, and `status` (`ok`, `failed`, or `error`). A per-pair input error (missing file, invalid JSON, profile mismatch) adds a bounded `error` text field instead of mismatches.
- **Usage errors:** when `--json` is requested, CLI usage errors still write one JSON object with `status: "error"`, zeroed summary fields, an empty `details` array, and a bounded `error` message to stdout, and exit 2. This includes unknown options, stray positionals, duplicate `--json`, and `--json=value`. `--self-test` cannot be combined with comparison flags.
- **Exit codes:** `0` all pairs passed, `1` a mismatch or per-pair input error (`status: "failed"`), `2` CLI usage error (`status: "error"`). These match the text-mode exit codes.
- **Strict CLI:** long options cannot be abbreviated; unknown options, duplicate `--json`, `--json=value`, mismatched `--baseline`/`--candidate` counts, odd positional counts, and stray arguments with `--self-test` are rejected with exit 2.

### Compare tool (planned in-game CLI)

```bash
townsmith-bench compare baseline.json new.json
```

Outputs a table of deltas and highlights regressions. This is the main planned tool for “did this optimization actually help?”; the script above is the current CI-usable implementation.

## 9. Implementation architecture

| Layer | Responsibility |
|---|---|
| **Benchmark controller (shell)** | Loads scene, applies settings, moves camera, disables input, samples frames |
| **Core simulation** | Deterministic tick, cohorts, buildings, agents, economy |
| **Metrics collector** | Frame-time ring buffer, percentiles, hitch counters, memory samples |
| **Result writer** | JSON/CSV export, hardware metadata, hashes |
| **Results UI** | Graph, table, rating, recommendations |
| **CLI (`tools/bench`)** | Headless and windowed runs, repeats, compare, CI mode |
| **Scene/route/settings assets** | Versioned fixtures under `benchmarks/` |

### Repository layout

```
benchmarks/
├── scenes/
│   ├── early.tsave
│   ├── mid.tsave
│   └── late.tsave
├── routes/
│   ├── early_flyover_v1.json
│   ├── mid_flyover_v1.json
│   ├── late_flyover_v1.json
│   └── late_street_v1.json
├── settings/
│   ├── standard_1080p_high.json
│   ├── standard_1080p_low.json
│   └── standard_1440p_high.json
├── baselines/
│   ├── rtx3060_1080p_high/
│   └── ...
└── results/
```

### Safety and isolation

- The benchmark loads a **copy** of the scene save in a temp directory.
- Autosave and achievements are disabled.
- The run can be canceled at any time.
- Modded benchmarks use a separate content manifest and are marked “not comparable.”
- Benchmark results are local by default; sharing is opt-in.

### Overhead

- Record one sample per frame into a preallocated ring buffer.
- Do not write to disk during the run; write the result once at the end.
- Avoid per-frame string formatting or allocations.
- Use the engine's frame time, and optionally GPU timestamp queries.
- Validate overhead by running with recording on/off and comparing the average; target <2%.

## 10. Performance targets

| Scene | Target on 8c/16t + RTX 3060 | Notes |
|---|---:|---|
| Early Settlement | 60 FPS / 1080p | World streaming and vegetation |
| Mid City | 60 FPS / 1080p | 100k citizens, ~25k buildings |
| Late Metropolis | ~30 FPS / 1080p | 1M citizens, 250k buildings, 2k active agents |
| Stress | Informational | Worst-case, max settings |
| Run variance | <5% average FPS | Median of 3 runs |
| Benchmark overhead | <2% | Recording must not change the result |
| Scene load | <30 s | Warm-up excluded from measurement |

These are targets, not guarantees. The benchmark exists to tell us where reality lands.

## 11. Open questions

- **Q-073:** Are Early/Mid/Late enough, or do we need separate day/night, winter, rain, and heavy-traffic benchmark scenes?
- **Q-074:** Should players be able to share/upload benchmark results? Local-only at launch; opt-in share code later?
- **Q-075:** Should the default benchmark use a standard preset or the player's current settings? Proposal: both, with the standard preset as the comparable one.
- **Q-076:** How long should routes be? Proposal: 90–180 seconds measured, 10–15 seconds warm-up.
- **Q-077:** Should modded benchmark scenes be supported at launch, or base-only?

See [[09 - Open Questions]] and [[10 - Decisions]].

## Settlement-tax city loop (2026-12-01)

`./scripts/bench_settlement_tax.sh` runs the mid scenario twice untaxed and twice with `--settlement-tax 5`, requiring byte-identical runs, the untaxed checksum `623f39c61b71b68a`, the taxed checksum `10a0dcf9a4f34eb2`, collected `12901.0`, and the stderr marker `SETTLEMENT_TAX rate=5 collected=12901.00 balance=13523.99 status=ok`.

## Measured baselines (2026-12-02)

Fresh host measurements at commit `1a03881` on the `perf/bench-baseline` branch. This table records what the machine produced; it does **not** change any target, threshold, or earlier result.

**Host:** AMD Ryzen 9 7950X (16 cores / 32 threads), 30 GiB RAM, CachyOS Linux 7.3.6-3-cachyos (x86_64), rustc 1.99.0 (b940084d7 2026-09-28).

### Core hot paths

`./scripts/bench_core.sh` (release build, 3 runs per bin; values are medians of the three runs).

| Bench | Metric | Value |
|---|---|---:|
| `townsmith-bench 100` | checkerboard mesh | 2.572 ms |
| `townsmith-bench 100` | hut mesh | 0.630 ms |
| `worldgen` | load | 128.415 ms |
| `worldgen` | reload | 128.493 ms |
| `worldgen` | edit | 0.147 ms |
| `terrain` | mesh | 1.497 ms |
| `terrain` | LOD 2 | 0.387 ms |
| `terrain` | LOD 4 | 0.102 ms |
| `cohort` | tick | 0.176 ms |
| `cohort` | tick p95 | 0.192 ms |
| `rooms` | detection | 2.079 ms |
| `city_layout` | early generate | 0.0055 ms |
| `city_layout` | mid generate | 0.463 ms |
| `city_layout` | late generate | 4.889 ms |
| `city_layout` | late checksum | `13094279148273860104` |
| `agents` | sparse tick | 0.194 ms |
| `agents` | sparse tick p95 | 0.232 ms |
| `agents` | dense tick | 0.893 ms |
| `agents` | dense tick p95 | 1.000 ms |
| `volume` | mesh | 73.955 ms |

The volume scene meshed 266,432 solid voxels into 293 quads with checksum `6fb7acce989419b7`.

### Voxel edit batch

`cargo run --release -p townsmith-bench --bin voxel_edits` (not part of `bench_core.sh`; the bin reports the median of its own 3 measured runs after one warm-up). Three process invocations agreed within ~3%; the table uses the first run.

| Command | Workload | Median | Edits/s | Checksum |
|---|---|---:|---:|---|
| `voxel_edits` | 256 batches × 1,024 = 262,144 edits (fills `MAX_EDIT_LOG`) | 3.242 ms | 80.9M | `0x11028267db516cf7` |
| `voxel_edits --smoke` | 16 batches × 64 = 1,024 edits | 0.0121 ms | 84.7M | `0xa1ed3507a4bd5678` |

Per-batch p50 on the full run was 0.0117 ms; `revision=256`, `len=262144`.

### Content loader

`content_loader` measures the two loader-v1 steps separately: `discover_packs` (walk the mods directory, read and validate each `mod.json`) and `resolve_load_order` (build the stable topological order from `requires`). The fixture writes `N` pack directories under `std::env::temp_dir()/townsmith-content-bench-<pid>-<n>`, each with a unique namespace (`ns000000`…), a unique ID (`ns000000:pack_000000`…), and a linear `requires` chain, then deletes the directory. Generation is untimed. The bin reports the median of 3 measured runs (1 run for `--smoke`) and folds the resolved IDs into an FNV-1a `order_checksum`, so two runs at the same `N` must agree on the order; only the timings vary.

This is a data-structure benchmark for loader scaling, not a render gate. It does not merge content, open documents, run scripts, or touch Godot.

```bash
cargo run --release -p townsmith-bench --bin content_loader -- --smoke
cargo run --release -p townsmith-bench --bin content_loader -- --packs 1000
```

| Command | Workload | Discover median | Resolve median | Order checksum |
|---|---|---:|---:|---|
| `content_loader --smoke` | 50 packs, 1 run | 9.080 ms | 0.032 ms | `21cf3a5a52fb48a1` |
| `content_loader --packs 1000` | 1,000 packs, 3 runs | 122.333 ms | 0.890 ms | `c38d72e557fbe175` |

A second 1,000-pack process run reported `discover_ms=107.188 resolve_ms=0.642` with the same checksum; discovery is dominated by per-pack filesystem access and page-cache state, while resolution stays sub-millisecond and scales with the dependency graph rather than the directory. Raw lines:

```text
CONTENT_LOADER packs=50 discover_ms=9.080 resolve_ms=0.032 order_checksum=21cf3a5a52fb48a1 status=ok
CONTENT_LOADER packs=1000 discover_ms=122.333 resolve_ms=0.890 order_checksum=c38d72e557fbe175 status=ok
```

### Content document merge

`content_merge` generates synthetic packs with `mod.json` plus the three v1 content documents, then times discovery, merge (document parse and load-order resolution included), and the per-run total. Fixtures live under `std::env::temp_dir()/townsmith-content-merge-bench-<pid>-<n>` and are deleted unless `--keep` is set. Generation is untimed; the checksum folds the merged `(kind, id)` order, so timings vary with page-cache state while the checksum does not.

```bash
cargo run --release -p townsmith-bench --bin content_merge -- --smoke
cargo run --release -p townsmith-bench --bin content_merge -- --packs 1000
```

| Command | Workload | Discover median | Merge median | Total median | Checksum |
|---|---|---:|---:|---:|---|
| `content_merge --smoke` | 50 packs / 300 definitions | 5.123 ms | 6.915 ms | 12.038 ms | `721bb1eee52c0b89` |
| `content_merge` | 1,000 packs / 6,000 definitions | 102.739 ms | 119.389 ms | 221.572 ms | `13e558a47a54a68d` |

A second 1,000-pack run reported `discover_ms=108.305 merge_ms=122.440 median_ms=230.746` with the same checksum. Raw lines (Ryzen 9 7950X, 16C/32T):

```text
CONTENT_MERGE packs=50 definitions=300 discover_ms=5.123 merge_ms=6.915 median_ms=12.038 checksum=721bb1eee52c0b89 status=ok
CONTENT_MERGE packs=1000 definitions=6000 discover_ms=102.739 merge_ms=119.389 median_ms=221.572 checksum=13e558a47a54a68d status=ok
```

### City loop

`./scripts/bench_city_loop.sh` passed against the committed `benchmarks/baselines/phase3_city_loop.json` with all checksums equal (`early 2c3f7f5addabcce4`, `mid 623f39c61b71b68a`, `late f8ca4399dfed44b0`). The matrix emits functional results only, so there is no new timing row.

> [!note] Comparison
> There is no committed core-benchmark JSON baseline, so the rows above are a first recorded reference rather than a regression diff. The render baseline (`rtx4080_1080p_gl_compatibility.json`) was not re-run: this measurement pass used headless core binaries and no Godot frame capture.

## Editor remesh (2026-12-08)

`./scripts/bench_editor_remesh.sh --smoke` (one run) or `--runs 3` measures a full 160 × 96 × 160 volume mesh against a chunk-local remesh after one edited chunk in the default 5 × 3 × 5 chunk volume. The fixture is the demo two-story house plus a fixed stone block in chunk `(2, 1, 2)`. `speedup` is `full_ms_median / chunk_ms_median`; `full_quads` and `chunk_quads` pin the meshes.

Local Ryzen 9 7950X, release build, 2026-12-08:

```text
{"bench":"editor_remesh","runs":3,"chunks":75,"voxels":[160,96,160],"chunk":[2,1,2],"chunk_size":32,"solid_voxels":266816,"full_ms_median":78.4776,"chunk_ms_median":0.9925,"speedup":79.07,"full_quads":305,"chunk_quads":24}
```

A single-run smoke reported `full_ms_median=76.2103`, `chunk_ms_median=0.8944`, `speedup=85.20` with the same quad counts. This is a developer-machine reference, not a CI threshold; times vary with host load, while the quad counts are deterministic.

### Atlas remesh cost (2026-12-12)

`./scripts/bench_editor_remesh.sh --runs 5 --atlas-uv2` adds a second measured phase that mirrors `_apply_voxel_layers` in `godot/editor.gd`: one palette colour per vertex, a persistent colour-keyed layer cache, the nearest-tile search on a cache miss, and the `UV2` attribute buffer. `--atlas` measures the layer lookup alone; `--atlas-uv2` includes the attribute write. The existing JSON line and its fields are unchanged; two new lines report the atlas cost:

```text
EDITOR_REMESH_ATLAS mode=full baseline_ms=76.9696 atlas_ms=76.9889 delta_pct=0.03 combined_ms=78.0583 assign_us=19.288 vertices=1220 uv2=1 layer_misses=4 layers_checksum=e74c3bd6473e0951
EDITOR_REMESH_ATLAS mode=chunk baseline_ms=0.9718 atlas_ms=0.9733 delta_pct=0.16 combined_ms=0.9829 assign_us=1.546 vertices=96 uv2=1 layer_misses=4 layers_checksum=1445f7bc2cb59415
```

`atlas_ms` is the sum of the mesh and assignment medians so the delta stays above the timer noise floor; `combined_ms` is the directly timed one-shot mesh-plus-assignment call. The full volume is 1,220 vertices (+0.03%, 19.3 µs), the edited chunk is 96 vertices (+0.16%, 1.55 µs). `uv2=0` runs report the same cost within noise: at these vertex counts the attribute write is dwarfed by the layer lookup.

**Interpretation.** The per-vertex layer rebuild is not a material share of the chunk remesh. At 96 vertices the Rust-equivalent assignment is 1.55 µs against a 0.97 ms chunk mesh, so the GDScript loop would have to be more than ~31× slower per operation before the loop alone reached 5%. Two caveats: this Rust equivalent measures the data work, not the GDScript interpreter, and it does not include Godot's `surface_get_arrays` copy plus `clear_surfaces`/`add_surface_from_arrays` rebuild, which is engine-side and cannot be represented by the dummy renderer. If that rebuild ever shows up in a real frame capture, moving UV2 emission into the Rust mesh builder would remove both the GDScript pass and the surface rebuild; today the measurement does not justify that change.

Advisory record: `benchmarks/baselines/editor_remesh_atlas.json` (Ryzen 9 7950X, release build, not a gate; `benchmarks/results/` stays local and gitignored by convention). `scripts/smoke_editor_remesh_atlas.sh` asserts the marker shape and prints `EDITOR_REMESH_ATLAS_SMOKE status=ok mode=1 uv2=1 delta=<pct>`.

## Chunk rebuild budget (2026-12-12)

`./scripts/bench_chunk_budget.sh --runs 3` flies the fixed `chunk_budget_v1` route (`benchmarks/routes/chunk_budget_v1.json`) over the seed-2026 Phase 0 terrain: a 2 × 2 chunk loop, 4 s warm-up, 24 s measured. `TerrainStreamer` keeps its existing 5 × 5 view (`view_radius=2`, `keep_radius=3`), two finished results polled per frame, and at most four commits per frame. The profiler records every frame in the measured window:

| Field | Meaning |
|---|---|
| `frames` | Process frames in the measured window |
| `frames_with_rebuilds` | Frames that applied at least one ready chunk |
| `rebuilt` | Chunks applied in the window |
| `rebuilt_per_frame_mean` / `rebuilt_per_frame_max` | Per-frame commit count on frames that rebuilt |
| `p50_ms` / `p95_ms` / `max_ms` | Per-rebuild-frame commit time (candidate sort + mesh apply), not worker generation |
| `deferred` | Chunk commits left staged because a frame hit the time budget |
| `dropped` | `chunks_dropped` (stale/out-of-range) plus `deferred` |
| `queue_depth_mean` / `queue_depth_max` | `queue.size() + ready_chunks.size()` after each frame |

The time budget is checked after each apply and always allows at least one chunk. Overflow stays in `ready_chunks` in the same priority order (nearest Chebyshev ring, then squared distance, then `x`, then `z`), so a deferred chunk keeps its previous mesh and is retried next frame. The profiler is exposed through the streamer's developer `stats()["rebuild"]` block and the benchmark JSON; it is not a permanent HUD row.

Headless runs print exactly one marker:

```text
CHUNK_BUDGET status=ok frames=3448 rebuilt=92 p50=0.066 p95=0.106 max=0.506 dropped=0 budget_ms=2.000
```

**Measured baseline** (`benchmarks/baselines/chunk_budget.json`, Ryzen 9 7950X, headless Godot 4.7.2, debug extension, 3-run median):

| Metric | Before (budget 0) | After (budget 2 ms) |
|---|---:|---:|
| Frames | 3446 | 3448 |
| Rebuilt | 92 | 92 |
| p50 | 0.066 ms | 0.066 ms |
| p95 | 0.106 ms | 0.106 ms |
| max | 0.461 ms | 0.506 ms |
| Deferred | 0 | 0 |
| Queue depth max | 14 | 14 |

**No functional tuning.** The existing four-commit cap already bounds rebuild applies: the measured p95 is ~0.11 ms and the median max ~0.5 ms, about 0.02% of the 24 s window. Lowering the budget to 0.5 ms only moved the median max to 0.60 ms (one apply can exceed the budget before the check) and deferred 0–1 chunks, so it was not justified. The 2 ms default is a defensive guard (≈19× measured p95, ≈4× measured max, below one eighth of a 60 FPS frame); it deferred 0 chunks. A forced `--budget-ms 0.05` probe shows the mechanism: 24 deferrals, the same 92 chunks rebuilt, and no work lost.

`./scripts/smoke_chunk_budget.sh` runs the deterministic contracts headless: priority-order stability, percentile math, the budget gate, marker field order, and a deferred chunk keeping its old mesh. It prints `CHUNK_BUDGET_SMOKE status=ok budget=1 defer=1 stable=1 marker=1`. Headless apply times are CPU-side; GPU mesh upload still needs a display-backed run, and the committed baseline is not a CI gate.

## Deterministic long-session soak (2026-12-09)

`cargo run -p townsmith-bench --bin soak -- --smoke` advances one game day with a forced save/load checkpoint; the full run defaults to 30 days with a checkpoint every 5, then reports tick count, RSS start/end, stalled construction, `.tmp` residue, and checksum drift. Floats are rounded to three decimals before hashing so JSON round-trip noise is not reported as drift. `scripts/soak_session.sh --smoke` prints `SOAK days=1 ... drift=0 status=ok` and writes a JSON report under `benchmarks/results/soak/`. `scripts/soak_session.sh --smoke --json` replaces that text with exactly one compact object:

```text
{"status":"ok","session":"soak","mode":"smoke","runs":1,"days":1,"ticks":288,"checkpoints":1,"drift":0,"save_failures":0,"stalled":0,"deterministic":true}
```

It carries no timestamp or absolute path, so repeated runs are byte-identical. The CLI is strict (duplicate flags, `--json=VALUE`, unknown flags, and stray positionals are rejected with exit 2); with `--json`, an argument or soak failure prints one bounded error object on stdout and a bounded diagnostic on stderr. A long run is evidence for docs/101, not a frame-rate gate.

## Peak-memory probe (2026-12-10)

`cargo run --release -p townsmith-bench --bin memory -- --scenario <city|save|streaming> [--smoke]`
measures peak RSS in a fresh child process, so the parent's own allocations never
contaminate the number. The parent re-emits the child's fields plus the scenario,
seed, and `status`, and exits non-zero on a harness error.

```text
MEMORY_PROBE scenario=city      peak_mb=5.05    delta_mb=2.38    status=ok
MEMORY_PROBE scenario=save      peak_mb=59.18   delta_mb=56.45   status=ok
MEMORY_PROBE scenario=streaming peak_mb=211.55 delta_mb=208.89  status=ok
```

The lines above are this workstation's `--smoke` run; the default scenes are much
larger (city ≈ 330 MB, save ≈ 408 MB with a 179 MB package, streaming ≈ 1.37 GB at
radius 7). `scripts/memory_probe.sh --scenario all` runs every scenario and can
emit JSON/Markdown; `scripts/smoke_memory_probe.sh` runs all three in smoke mode
and prints `MEMORY_PROBE_SMOKE status=ok scenarios=3`.

Reference budgets are **advisory until measured on target hardware**: city ≤ 512 MB,
save ≤ 640 MB, streaming ≤ 2048 MB. They exist to catch order-of-magnitude
regressions, not to gate a release; the 1M render gate owns VRAM.

## Placement query spatial index and checksum cache (2026-12-25, updated 2026-12-26)

`cargo run --release -p townsmith-bench --bin placement_queries` builds a
deterministic 250,000-placement 4 m grid and compares the linear reference
planners with the store's cached 32 m XZ `PlacementQueryIndex` for a 240 m
near-radius query (limit 256) and a 300 m × 300 m bounded compact query
(limit 4,096). Since Wave 106 Task 9, both indexed loops also call
`PlacementStore::checksum()` per query, mirroring the bridge's near/compact
query metadata path. Candidate counts, visited cells, matched/selected counts,
cache counters (`checksum_rebuilds=1`, deterministic `checksum_hits`),
`rebuild_ms`, and `selected_checksum` are deterministic; milliseconds are
median timings and a local reference, not a CI threshold. `--smoke` runs 10,000
placements with 3 runs × 2 batch (`checksum_hits=12`); `--placements N`,
`--runs N`, and `--batch N` override the defaults.

```text
PLACEMENT_QUERIES placements=250000 near_linear_candidates=250000 near_indexed_candidates=16384 near_indexed_cells=256 near_linear_ms=1.4653 near_indexed_ms=0.4700 near_speedup=3.12 near_matched=11304 near_selected=256 compact_linear_candidates=250000 compact_indexed_candidates=6400 compact_indexed_cells=100 compact_linear_ms=1.1326 compact_indexed_ms=0.0537 compact_speedup=21.11 compact_matched=5776 compact_selected=4096 rebuild_ms=10.2515 checksum_rebuilds=1 checksum_hits=80 checksum_parity=1 selected_checksum=150697fad1369b2c status=ok
```

Local Ryzen 9 7950X, release build, 2026-12-26: the near query scans 16,384
candidates in 256 cells instead of 250,000 placements (15.3× fewer candidates;
3.08–3.30× wall speedup with cached checksum metadata because the 11,304
matches still sort nearest-first), and the bounded compact query scans 6,400
candidates in 100 cells instead of 250,000 placements (39× fewer candidates;
18.18–21.11× wall speedup with cached checksum metadata). Three default runs on
this machine reported `near_linear_ms=1.4653–1.5605`,
`near_indexed_ms=0.4642–0.4803` (`near_speedup=3.08–3.30`),
`compact_linear_ms=1.0328–1.1326`, `compact_indexed_ms=0.0529–0.0568`
(`compact_speedup=18.18–21.11`), and `rebuild_ms=9.8143–10.4017`, all with
`checksum_rebuilds=1 checksum_hits=80 checksum_parity=1` and the same counts
and `selected_checksum`. Lazy query-index construction cost 9.8–10.4 ms for
250,000 placements.

**Before/after checksum metadata (same machine, release, 2026-12-26).** On
master `e0f392ab`, the query planner alone measured `near_indexed_ms=0.4634`
and `compact_indexed_ms=0.0544`; adding the bridge's per-query
`store.checksum()` call without a cache made the indexed loops measure
`near_indexed_ms=173.8705` and `compact_indexed_ms=173.1202` (full-store JSON
serialization each call). With the derived checksum cache, the indexed loops
including checksum metadata measure `near_indexed_ms=0.4642–0.4803` and
`compact_indexed_ms=0.0529–0.0568` — about **360×/3,200× faster** than the
uncached metadata path and within noise of the planner alone. The cache is
populated once per store (`checksum_rebuilds=1`), reused for all 80 indexed
metadata reads (`checksum_hits=80`), and `checksum_parity=1` confirms it equals
a fresh serialization (a repeat default run reported the same counters and
`selected_checksum=150697fad1369b2c`). The cached checksum is derived,
non-serialized state excluded from saves, equality, and checksum bytes;
mutation methods invalidate it and direct edits use
`invalidate_checksum_cache`/`rebuild_checksum_cache` (with the query-index
hooks also dropping it). Placement/load/undo mutations therefore keep saves
and checksums byte-identical. These are CPU-only microbenchmark numbers; UI
overlay frame cost still needs display-backed target-hardware measurement.

## Content definition listing (2026-12-26)

`cargo run --release -p townsmith-bench --bin content_definitions` builds a
deterministic multi-pack `RuntimeContent` in memory (default 1,000 packs × 6
definitions = 6,000 resolved definitions, 1,000 per kind) and measures read-side
definition listing and serialization. The full listing phase renders every
definition in `DEFINITION_KINDS` order and sorted ID order into one compact JSON
payload (entry shape mirrors the structured read surface:
`status/kind/id/found/name/source/pack_id/pack_version/definition`), then drops
it after recording entry/byte counts and FNV-1a order/listing checksums. Five
paged walks mirror the content-definition listing contract with bounded pages,
exclusive `<kind>:<id>` cursors, default 50 / max 200 page sizes, and kind or
namespace-prefix filters; each walk is checked for exact parity against the
sorted full-list order checksum, filtered entry count, and expected page count,
and full/paged payload bytes and checksums are pinned across runs. No definition
payload is printed and fixture totals are capped.

```bash
cargo run --release -p townsmith-bench --bin content_definitions -- --smoke
cargo run --release -p townsmith-bench --bin content_definitions
```

**Smoke** (`--smoke`, 16 packs / 96 definitions, page size 50, 1 run,
Ryzen 9 7950X release build, 2026-12-26): `timings_ms` were full listing 0.463,
all default 0.293, all max 0.347, kind default 0.054, namespace max 0.308,
kind+namespace default 0.057; both runs produced byte-identical markers:

```text
CONTENT_DEFINITIONS_BENCH packs=16 defs_per_pack=6 definitions=96 runs=1 page_size=50 listing_entries=96 listing_bytes=34116 listing_checksum=0x74537c437852bc24 order_checksum=0x574b095acdb553f9 paged_all_default_pages=2 paged_all_default_entries=96 paged_all_default_bytes=34387 paged_all_default_checksum=0xabe9c9975c3da549 paged_all_max_pages=1 paged_all_max_entries=96 paged_all_max_bytes=34108 paged_all_max_checksum=0x9c9cba25b04df3ea paged_kind_default_pages=1 paged_kind_default_entries=16 paged_kind_default_bytes=5713 paged_kind_default_checksum=0x88afdc1a33b77fe8 paged_namespace_max_pages=1 paged_namespace_max_entries=96 paged_namespace_max_bytes=34112 paged_namespace_max_checksum=0x8d2c3bdf77c14894 paged_kind_namespace_default_pages=1 paged_kind_namespace_default_entries=16 paged_kind_namespace_default_bytes=6409 paged_kind_namespace_default_checksum=0x52075293f98324c1 parity=1 documents_checksum=blake3:de887c0805db5ae2d090c98cd8848aa7d193bcd83fcdab17d21e4a9ac0050b7e status=ok
```

**Release** (`packs=1000 defs_per_pack=6 definitions=6000 runs=3 page_size=50`,
three separate process invocations on the same Ryzen 9 7950X / rustc 1.99.0,
2026-12-26). The timings below are median per-invocation medians and are
machine-local samples, not CI thresholds:

| Phase | Pages | Entries | Payload bytes | Payload checksum | Median ms (3 invocations) |
|---|---:|---:|---:|---|---:|
| full listing | — | 6,000 | 2,117,260 | `0xbe0925b3362f7ebf` | 39.8–48.8 |
| all default (50) | 120 | 6,000 | 2,150,921 | `0x6f2cc2ab7cbc31b0` | 39.6–43.6 |
| all max (200) | 30 | 6,000 | 2,125,511 | `0xb5a4d50b578bba9e` | 23.8–30.3 |
| kind default (`recipes`, 50) | 20 | 1,000 | 349,795 | `0xf449ff3197aac06c` | 3.63–3.86 |
| namespace max (`pack00`, 200) | 3 | 594 | 210,405 | `0xa8c1eb09eae408f0` | 2.33–2.65 |
| kind+namespace default (`buildings`, `pack00`, 50) | 2 | 99 | 38,867 | `0x4d1abcd05f107543` | 0.36–0.44 |

Deterministic identity for the release fixture:
`listing_entries=6000`, `listing_bytes=2117260`,
`listing_checksum=0xbe0925b3362f7ebf`, `order_checksum=0xfc2599f613548979`,
`paged_*_pages/entries/bytes/checksum` matching the table with `parity=1`, and
`documents_checksum=blake3:f26bdad4fbfcc685f5d781800c08c829c3c50a9042aa710067ce5e255fedcc44`.
Runs vary only in the `timings_ms` line; each reported identical markers.
`--packs N`, `--defs-per-pack N` (minimum 6), `--page-size N` (1–200), and
`--runs N` override the defaults; `--smoke` pins the fixture bytes/checksums
above and exits 2 on usage errors. The existing `runtime_content` benchmark is
untouched and its smoke still reports
`packs=16 definitions=96 checksum=9d2cfc0d0cf0199d067f1422a31c4af1249fb46d42057a8a0c28bc19ef9962df`.

## Land-value per-cell and cached state (2026-12-26)

`cargo run --release -p townsmith-bench --bin land_value_cell` measures the
read-only `land_value_cell(seed, cell_x, cell_z)` query equivalent and full
cached land-value refresh/state derivation over one deterministic fixture using
only the public `core_city` surface (no Godot bridge or server). The fixture
builds `--placements` placements on a 12 m grid with 8 m footprints (every
fifth completed placement is an industrial `base:workshop`, the rest are
residential `base:cottage`; every 17th placement stays incomplete so filtering
is exercised; deterministic worn conditions decay against a 30-day simulated
economy clock). It also includes operational school/clinic/fire/police and
water/power sites on a coarse grid with mixed tiers, painted park/residential/
industrial zone cells, road segments, three settlements (Alpha and Beta carry
tracked covered crime states with rates 0.35 / 0.60; Gamma stays untracked for
the police-coverage fallback), and the corresponding crime store.

- **Per-cell pass:** `--cells` deterministic whole-metre samples split across
  completed placement centres, guaranteed open ground between placements, and a
  coarse world grid. Each sample computes the exact bridge-equivalent signal
  path (completed-placement occupancy and live condition, operational service
  and utility coverage, 64 m park share, tracked crime safety and final policy
  penalty, nearest completed industry proximity, road noise), folds the
  bridge's per-cell FNV-1a checksum into the pass checksum, and records narrow
  counters. Every sampled placement centre is independently verified against
  the cached row fields: score bits, all 11 signals, tracked-crime policy, and
  residential/business monthly rents (`center_parity`/`open_ground_parity`
  counts, `signals_parity=1`, `rents_parity=1`). Open-ground samples verify
  `placement_id` is absent and condition stays pristine.
- **State refresh/state pass:** each measured state run creates a fresh
  `LandValueStore`, runs the bridge-equivalent completed-placement filter,
  industry-center build, signal collection, stale removal, and
  `set_placement` updates (`refresh_ms`), then derives the crime-penalized
  cached rows, totals, and `LandValueStore::checksum()` equivalent to
  `land_value_state()` (`state_ms`, row count and checksum in the marker).
- **Read-only verification:** placement, road, construction, economy, service,
  utility, zone, settlement, and crime checksums are captured before the run
  and must be byte-identical after every cell pass and state refresh; the
  baseline cached land-value store checksum/rows must also be unchanged
  (`readonly=1`). Invalid query cases mirror the bridge's `invalid_seed`,
  `invalid_coordinate`, and `coordinate_out_of_range` rejection
  (`invalid_queries=6`) without mutating stores.

The per-cell equivalent scans completed placements for each sampled cell, so
the default 20,000 placements × 1,000 sampled cells is 20M placement checks per
pass; 200,000 sampled cells at that fixture size would take roughly 130 s per
pass, so the default keeps a release run near 2.5 s. `--placements N`,
`--cells N`, and `--runs N` override the defaults (strict parsing, bounded
caps, bad args exit 2). Timings are median wall-clock samples from this machine
on a separate `timings_ms` line and are not a CI threshold; the
`LAND_VALUE_CELL_BENCH` marker contains only deterministic counters, parity
flags, and checksums. `--smoke` pins the smoke cell/state/derived checksums
below.

```bash
cargo run --release -p townsmith-bench --bin land_value_cell -- --smoke
cargo run --release -p townsmith-bench --bin land_value_cell
```

**Smoke** (`--smoke`, 2,048 placements / 192 sampled cells / 3 runs, Ryzen 9
7950X release build, rustc 1.99.0, 2026-12-26): `timings_ms` were
`cell_ms=6.5301 ns_per_cell=34010.74 refresh_ms=1.9372
refresh_ns_per_row=1004.8 state_ms=2.0678 state_ns_per_row=1072.5`; two runs
produced identical deterministic markers:

```text
LAND_VALUE_CELL_BENCH placements=2048 completed=1928 incomplete=120 roads=40 services=64 utilities=32 zone_cells=102 settlements=3 cells=192 runs=3 sample_centers=64 sample_open=64 sample_grid=64 occupied_cells=68 open_ground_cells=124 center_parity=64 open_ground_parity=64 signals_parity=1 rents_parity=1 tracked_crime_cells=80 untracked_crime_cells=112 penalized_cells=80 industry_cells=144 road_noise_cells=144 park_cells=138 worn_cells=68 invalid_queries=6 cell_checksum=0x14c89240ef85e44c state_rows=1928 land_value_total=3528.652 rent_total=3075167.500 land_value_checksum=0x4c4f321c5d84ff67 state_derived_checksum=0xae00e65bebeb8714 placement_checksum=0xed4151280eb4898a road_checksum=0xc45d2de17cf6da82 construction_checksum=0x272ec4e864d091d4 economy_checksum=0x4654cd13360679c3 services_checksum=0x2ebf95bdc7ab3397 utilities_checksum=0xe13860a8f0a68162 zones_checksum=0xcf6970d77ed93554 settlements_checksum=0xc4c0e8b899a371ac crime_checksum=0x3f4996e77b923045 parity=1 readonly=1 status=ok
```

**Release** (defaults: 20,000 placements / 1,000 sampled cells / 3 runs; three
separate process invocations on the same Ryzen 9 7950X / rustc 1.99.0,
2026-12-26). The timings below are median per-invocation medians and are
machine-local samples, not CI thresholds:

| Phase | Work | Median ms (3 invocations) | Per-item |
|---|---:|---:|---:|
| per-cell query pass | 1,000 cells (20M placement scans) | 687.308–692.859 | 687,308–692,859 ns/cell |
| full cached refresh | 18,824 completed rows | 117.932–118.256 | 6,265–6,282 ns/row |
| state rows/totals/checksum | 18,824 derived rows | 18.438–18.573 | 980–987 ns/row |

All three invocations reported the following identical deterministic marker and
only differed in the `timings_ms` line:

```text
LAND_VALUE_CELL_BENCH placements=20000 completed=18824 incomplete=1176 roads=72 services=64 utilities=32 zone_cells=985 settlements=3 cells=1000 runs=3 sample_centers=334 sample_open=333 sample_grid=333 occupied_cells=437 open_ground_cells=563 center_parity=334 open_ground_parity=333 signals_parity=1 rents_parity=1 tracked_crime_cells=486 untracked_crime_cells=514 penalized_cells=486 industry_cells=892 road_noise_cells=844 park_cells=890 worn_cells=437 invalid_queries=6 cell_checksum=0xcefa3c0370a49fa5 state_rows=18824 land_value_total=27990.076 rent_total=24557515.171 land_value_checksum=0x5e69d01ff8ac8308 state_derived_checksum=0x8833f9ecfbc11121 placement_checksum=0xc951198613e97153 road_checksum=0x66b806327246bc7c construction_checksum=0x8649e4577a67e354 economy_checksum=0x4654cd13360679c3 services_checksum=0x90e800883697f9a3 utilities_checksum=0xcd10aac8f0c20398 zones_checksum=0xe038394b1f8f28e9 settlements_checksum=0x7dbe2fa25b156a7f crime_checksum=0x3f4996e77b923045 parity=1 readonly=1 status=ok
```

The existing `runtime_content`, `content_definitions`, and
`placement_queries --smoke` benches still report their pinned smoke identities
(`runtime_content`: `packs=16 definitions=96
checksum=9d2cfc0d0cf0199d067f1422a31c4af1249fb46d42057a8a0c28bc19ef9962df`;
`content_definitions`: `definitions=96 parity=1
documents_checksum=blake3:de887c0805db5ae2d090c98cd8848aa7d193bcd83fcdab17d21e4a9ac0050b7e`;
`placement_queries`: `placements=10000 checksum_parity=1
selected_checksum=860029f6f3f321b3`).
