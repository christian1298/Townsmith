---
title: M0 Gate Evidence
project: Townsmith
status: active
updated: 2026-12-21
tags:
  - townsmith
  - release
  - qa
  - m0
  - evidence
---

# 108 — M0 Gate Evidence

> [!summary]
> A full local rehearsal of the M0 release gate on **2026-12-16** at commit **`0b59b13b`**. Every automated M0 smoke, the Rust format/lint/test gate, the server save/network smokes, the save goldens, and both determinism pairs passed. The **only** remaining M0 acceptance item is the recorded 30–45 minute human playtest (Q-101), which cannot be produced by automation.
>
> **Gate status: PASS WITH CAVEATS** — all automated evidence is green; the external human playtest is still outstanding. See §8.

## 1. Scope

This doc records a rehearsal of the evidence required to call M0 done ([[94 - Vertical Slice M0]], [[97 - M0 Release Note]], [[101 - Phase 8 Release Readiness]]). It is evidence, not a new contract: the canonical lists still live in `scripts/m0_smoke_list.sh` and `.github/workflows/ci.yml`.

The rehearsal covers:

1. The canonical M0 smoke list and every listed smoke.
2. The Rust gate that CI runs: format, clippy, workspace tests.
3. The server save/network smokes, stats, and chain verification.
4. The committed save goldens.
5. Two-run determinism for the world scene and the 3D multiplayer world client.

It does **not** cover the recorded human playtest, reference-hardware rendering, the 24-hour four-player soak, or the 1M render gate.

## 2. Environment

| Item | Value |
|---|---|
| Date | 2026-12-16 |
| Commit | `0b59b13bbb1e0b21677a46b8b1ee9be735126042` (`0b59b13b`, `origin/master`) |
| Branch | `docs/m0-gate-refresh` (worktree `../Townsmith-feat/m0-gate-refresh`) |
| OS | Linux 7.3.8-1-cachyos x86_64; `/media/Y` mounted `fuseblk` with `default_permissions` |
| CPU / RAM | 32 logical cores / 30 GiB |
| Rust | `cargo 1.99.0 (5f94df478 2026-08-27)`; `rustc 1.99.0 (b940084d7 2026-09-28)` |
| Godot | `4.7.2.stable.official.ed1daf0bf`, `/home/chris/.local/bin/godot` |
| GDExtension | `bash scripts/build_godot_ext.sh debug` → `BUILD_INFO version=0.1.0 commit=0b59b13b dirty=0` |
| User | Unprivileged `chris` (the permission tests below run without root) |

Temporary logs from the rehearsal were written under `/tmp/opencode/m0gate_refresh/`; they are not committed.

## 3. Canonical M0 smokes

The list is machine-derived, not copied by hand:

```bash
bash scripts/m0_smoke_list.sh          # 17 names
bash scripts/m0_smoke_list.sh --names  # same order
bash scripts/smoke_m0_list.sh          # drift guard
GODOT=/home/chris/.local/bin/godot ./scripts/smoke_m0.sh /tmp/opencode/m0gate_refresh/aggregate
```

Drift guard:

```text
M0_LIST status=ok entries=17 missing=0 stale=0
```

Aggregate result:

```text
M0_SMOKE status=ok smokes=17 log=/tmp/opencode/m0gate_refresh/aggregate
```

Every listed smoke ran in order through the aggregate; each log's final acceptance marker is below. **17/17 passed, 0 failed.**

| # | Smoke | Exit | Exact final marker |
|---|---|---|---|
| 1 | `main_menu` | 0 | `MAIN_MENU_FORWARD --smoke chunks=9 status=ok` |
| 2 | `campaign_panel` | 0 | `CAMPAIGN_PANEL_SMOKE status=ok checks=19` |
| 3 | `resume` | 0 | `RESUME_SMOKE status=ok placements=1` |
| 4 | `world_scene` | 0 | `WORLD_SCENE rooms=4 preview=ok water=ok rotate=ok edits=ok chunk_cells=ok place=ok roads=ok lots=ok settlements=ok build=ok done=ok trades=ok render=ok structure=ok age=ok research=ok tutorial=ok starter=ok named=ok citizens=ok citizen_rows=ok content_i18n=ok content_ui=ok follow=ok citizen_i18n=ok materialization=ok materialization_step=ok materialization_fade=ok movement_scene=ok movement_pool=ok movement_routes=ok movement_lod=ok occupancy=ok industry=ok utilities=ok services=ok economy=ok dashboard=ok district_ui=ok policy_ui=ok policy_edit=ok district_select=ok settlement_select=ok settlement_detail=ok dashboard_tax=ok dashboard_tax_projection=ok dashboard_claim=ok dashboard_transfer=ok dashboard_release=ok dashboard_rename=ok dashboard_members=ok dashboard_member_cap=ok heatmap_ui=ok heatmap_modes=ok hud_i18n=ok hud_body_i18n=ok hud_status_i18n=ok dashboard_body_i18n=ok advisor_i18n=ok advisor_detail_i18n=ok modal_i18n=ok number_i18n=ok traffic=ok select=ok enter=ok return=ok save=ok load=ok guard=ok lifecycle_scene=ok campaign_hud=ok status=ok` |
| 5 | `pause_menu` | 0 | `PAUSE_MENU_SMOKE status=ok` |
| 6 | `save_as` | 0 | `SAVE_AS_SMOKE status=ok` |
| 7 | `controls_help` | 0 | `CONTROLS_HELP_SMOKE status=ok` |
| 8 | `playtest_capture` | 0 | `PLAYTEST_CAPTURE status=ok stages=8 completed=8 issues=2 report=ok export=/tmp/tmp.vfSau1UOOv/q101_capture_2.json friction=0/8/0 marks=0 help=0/0/0` (fixture data; the script asserts `issues=2` and prints `PLAYTEST_CAPTURE_DETERMINISTIC OK`) |
| 9 | `autosave_ui` | 0 | `AUTOSAVE_UI_SMOKE status=ok` |
| 10 | `autosave_dirty` | 0 | `AUTOSAVE_DIRTY_SMOKE status=ok` |
| 11 | `autosave_async` | 0 | `AUTOSAVE_ASYNC_SMOKE status=ok` |
| 12 | `campaign_intro` | 0 | `CAMPAIGN_INTRO_SMOKE status=ok` |
| 13 | `campaign_toast` | 0 | `CAMPAIGN_TOAST_SMOKE status=ok` |
| 14 | `campaign_trade` | 0 | `CAMPAIGN_TRADE_SMOKE status=ok` |
| 15 | `campaign_balance` | 0 | `CAMPAIGN_BALANCE_SMOKE status=ok` |
| 16 | `save_slots` | 0 | `SAVE_SLOTS_SMOKE status=ok` |
| 17 | `main_menu_slots` | 0 | `MAIN_MENU_SLOTS_SMOKE status=ok runs=2` |

Sample underlying contract lines from the same runs:

```text
MAIN_MENU_SLOTS_SMOKE status=ok runs=2
SLOT_META status=ok checks=2 pop=1 age=1 legacy=1
AUTOSAVE_ASYNC status=ok checks=13 synced=1 busy=1 cleaned=1 prepare_ms=0.45
CAMPAIGN_BALANCE status=ok checks=14 treasury=100000 loan=50000 founded=10
SAVE_AS status=ok checks=61 empty=1 occupied=1 confirm=1 cancel=1 focus=1
CONTROLS_HELP status=ok checks=19 rows=41
PAUSE_MENU status=ok checks=62 a11y=1 focus=1 pad=1
```

> [!note] List count drift
> The canonical list now has **17** entries (`main_menu_slots` joined after the older 16). Several docs ([[00 - Start Here]], [[94 - Vertical Slice M0]], [[97 - M0 Release Note]], [[100 - Manual Test Checklist]]) still quote `M0_SMOKE status=ok smokes=16`. The list, the local aggregate, and the CI matrix are the source of truth; the doc counts are stale but the commands are unchanged. This doc records the observed 17.

### JSON aggregate

`scripts/smoke_m0.sh` keeps the text marker as the default. `--json` prints exactly one compact object on stdout instead; progress lines and failure diagnostics stay on stderr:

```json
{"status":"ok","smokes":17,"log":"/tmp/opencode/m0gate_refresh/aggregate"}
{"status":"error","step":"world_scene"}
```

`log` is the same resolved directory the text marker prints. A failing smoke stops the run, prints the error object, and exits 1; a missing Godot binary keeps its exit 2 and prints `{"status":"error","step":"godot"}`. Arguments are strict: at most one log-dir plus `--json` (or `--self-test` alone); duplicate `--json`, `--json=VALUE`, unknown flags, and a second positional print a bounded stderr diagnostic and exit 2. `--self-test` runs fixture checks against a temporary fake list, fake smokes, and a fake Godot stub without writing the repository, and prints `M0_JSON_SELFTEST cases=N status=ok`.

### JSON shard runner

`scripts/run_m0_smokes.sh` keeps the text markers as the default. `--json` prints exactly one compact object on stdout instead:

```json
{"status":"ok","count":17,"names":[{"name":"main_menu","script":"scripts/smoke_main_menu.sh"}]}
{"status":"ok","shard":0,"shards":4,"count":5,"smokes":["main_menu","campaign_panel","resume","world_scene","pause_menu"]}
```

`--names --json` wraps the canonical array from `scripts/m0_smoke_list.sh --json` as `names`; a shard lists the smokes it actually ran. A failing smoke stops the shard and prints `{"status":"error","shard":0,"step":"<name>"}` with exit 1. Progress lines and failure diagnostics stay on stderr, and each smoke's verbose output goes to a temporary log, so stdout stays exactly one object. Arguments are strict: at most two numeric positionals (none with `--names`), no duplicate flags, no `--json=VALUE`, no unknown flags; a violation prints a bounded stderr diagnostic and exits 2. `--self-test` drives fixture stubs through the test-only `TOWNSMITH_M0_SMOKE_FIXTURES` override without running a real smoke and prints `M0_SHARD_JSON_SELFTEST cases=N status=ok`.

## 4. Rust gate (CI-equivalent)

| Command | Result | Evidence |
|---|---|---|
| `cargo fmt --all -- --check` | **Pass** | exit 0, no diffs |
| `cargo clippy --workspace --all-targets -- -D warnings` | **Pass** | exit 0, `Finished dev profile ... in 20.82s`, no warnings |
| `cargo test --workspace` | **Pass** | exit 0, **2,998 passed, 0 failed, 2 ignored** across 104 result blocks |

The two ignored tests are intentional regenerators, not skipped coverage:

```text
test regenerate_save_goldens ... ignored, writes benchmarks/saves; run explicitly to regenerate after a schema change
test regenerate_migration_fixture ... ignored, writes benchmarks/saves; run explicitly to regenerate the migration fixture
```

### Permission-test caveat

The rehearsal brief expected about five environmental failures on this `/media/Y` mount (`auth::bans`, accounts `0600`, TLS key mode). **They did not reproduce here.** The full suite, including:

```text
test auth::accounts::tests::file_mode_is_required_and_written_0600 ... ok
```

passed under the unprivileged user. `/media/Y` is `fuseblk` with `default_permissions`, which enforced the mode bits the tests assert on this run.

This is a caveat, not a failure: the recorded result is **0 permission-test failures**, so there is nothing to excuse. On a mount that normalizes mode bits (some SMB/FAT configurations), the same five tests may fail; that remains environmental and must not be "fixed" in `./scripts/check.sh`. `./scripts/check.sh` itself was not used as the gate here because it also runs locale/content/tool self-tests and a cold release build; its constituent Rust steps above were run directly, matching the CI `Rust` job.

## 5. Server save/network gate

All commands used the release binary built with:

```bash
cargo build --release -q -p townsmith-server
```

and run as `./target/release/townsmith-server <args>`.

| Command | Exit | Marker |
|---|---|---|
| `--loopback-smoke` | 0 | `SERVER_PROTOCOL status=ok frames=8 checksum=e2f15a193149bb86` · `SERVER_AUTHORITY status=ok commands=6 checksum=70e25aff45867b94` · `SERVER_ROLES status=ok sessions=3 role_checks=4 rate_limited=1 audit=65 checksum=b6ab299531341226` · `SERVER_RESUME status=ok sessions=2 commands=5 frames=11 resumed=true tick=1 checksum=157ba83a1acf65dd` · `SERVER_INTEREST status=ok center=0.0,0.0 radius=16.0 visible=1 roads=1 truncated=false buildings=1 buildings_truncated=false tick=2 checksum=6d92be74bdbc11f5` · `SERVER_TIME_VOTE sessions=7 votes=3 passed=1 failed=1 cancelled=1 paused=false checksum=ec840a35bac5065a status=ok` |
| `--resume-smoke` | 0 | `SERVER_RESUME status=ok sessions=2 commands=5 frames=11 resumed=true tick=1 checksum=157ba83a1acf65dd` |
| `--save-load-smoke` | 0 | `SERVER_SAVE status=ok action=save reason=disconnect path=/tmp/townsmith-save-loopback-217575/world.json bytes=933 tick=2 checksum=70e25aff45867b94 backup_rotated=false` · `SERVER_SAVE status=ok action=loopback bytes=933 tick=2 checksum=70e25aff45867b94` |
| `--placement-smoke` | 0 | `SERVER_PLACEMENT placed=1 duplicate=1 policy=1 funds=1 overlap=1 save=1 reload=1 checksum=d26569ec3dc6b464 status=ok` |
| `--stats --save benchmarks/saves/migration_v1_min.json` | 0 | `SERVER_STATS status=ok version=1 content=base bytes=2102 buildings=131 roads=0 placements=1 population=3277 districts=0 checksum=70a7cee6ef0af6ee` |
| `--verify-all --save benchmarks/saves/migration_v1_min.json` | 0 | `SERVER_VERIFY_ALL status=ok files=1 primary=ok newest=migration_v1_min.json checksum=1765caec5f9068bc9583232e338a319d8781382baca4d4da7fc5ba585dd6b861` |

The `--save-load-smoke` temp directory name varies per run; the bytes/checksum marker is pinned. `--stats` and `--verify-all` require the space-separated `--save PATH` form; `--save=PATH` is rejected by design. `--verify-all` also printed its per-file SHA-256 line for `benchmarks/saves/migration_v1_min.json`.

## 6. Save goldens and determinism

| Check | Result | Evidence |
|---|---|---|
| `bash scripts/check_save_goldens.sh` | **Pass** | `SAVE_GOLDEN files=4 roundtrip=4 status=ok` · `SAVE_GOLDEN_SMOKE status=ok` |

`bash scripts/check_save_goldens.sh --json` emits one compact deterministic
JSON summary (`status=ok`, `tests=1`, `files=4`, `roundtrip=4`) and
`--self-test` ends with `SAVE_GOLDEN_SELFTEST status=ok cases=7`; see
[[75 - Save Load Stress]] §7.4 for the schema, bounds, and exit codes.
| `GODOT=... bash scripts/smoke_world_scene.sh` × 2, compare all 16-hex `checksum=` markers | **Identical** | 9 marker lines per run; `diff` empty. Observed checksums: `DASHBOARD_TAX checksum=f6157dd0a4cde82f`, `DASHBOARD_TAX_PROJECTION checksum=f6157dd0a4cde82f`, `DASHBOARD_CLAIM checksum=f8692652602f56e8`, `DASHBOARD_MEMBERS checksum=9d33da671d6fdf9d`, `DASHBOARD_RENAME checksum=45da94728c590cb4`, `DASHBOARD_RENAME_SMOKE checksum=45da94728c590cb4`, `DASHBOARD_TRANSFER checksum=89b877bb199c2b75`, `DASHBOARD_RELEASE checksum=259bd56e65a71a33`, `HEATMAP_UI checksum=3cba652232a478a0` |
| `GODOT=... bash scripts/smoke_mp_world_client.sh` × 2 | **Pass, identical** | Works headless (no display). Each script run performs its own internal two-run comparison, then the two external runs matched line-for-line (including session id). Each run printed: `MP_WORLD_CLIENT_SMOKE status=ok runs=2 tick=6 population=3277 balance=100000 roads=6 buildings=4 checksum=6a238e448b0d0d76 road_checksum=48aff8a44b921666 building_checksum=a98d781faa5c1d5b zero_roads=0 zero_buildings=0` |

The multiplayer client's internal contract also pins its own two runs: main, zero-view, pause, a11y, interest-revision, placement-delta, and server checksums must diff clean. Both external runs shared `checksum=6a238e448b0d0d76`, `road_checksum=48aff8a44b921666`, and `building_checksum=a98d781faa5c1d5b`.

## 7. Failures, diagnostics, and notes

**No automated gate command failed.** Every command above exited 0 and printed its expected marker.

Non-failures and observations:

- The brief's expected five permission-test failures did not occur on this mount (§4); the unprivileged mode-bit assertion passed.
- `M0_SMOKE smokes=16` in older docs is stale; the list now has 17 entries (§3).
- `playtest_capture` prints `issues=2` because the smoke fixture intentionally fills two issue rows; the script asserts that count and the deterministic diff, so it is a pass. The `main_menu`, `main_menu_slots`, and `save_slots` logs likewise contain expected JSON-parse diagnostics from corrupt-save fixtures.
- The `save_as` smoke log contains four non-fatal `SCRIPT ERROR: Invalid assignment of property or key 'icon_max_width'` diagnostics from `godot/pause_menu.gd` while rendering slot thumbnails. The smoke exited 0 and all 61 checks passed; this docs-only evidence refresh did not change game code.

## 8. Remaining M0 acceptance item: the recorded human playtest

This item alone cannot be produced by the agent or by CI. [[94 - Vertical Slice M0]] M0.6 and [[101 - Phase 8 Release Readiness]] ("New-player completion without help") remain **External**. Exported reports belong under `docs/playtest/`; see [docs/playtest/README.md](playtest/README.md) for the directory layout (that companion path may arrive in a separate docs change).

Use the fresh-tester runbook in [[playtest/README|M0 playtest handoff]] for profile setup, default-save protection, capture commands, export/validation, and cleanup. The contract summary is below.

**What must be recorded**

- A fresh tester (who has not read [[65 - Tutorial]] or this vault) plays the M0 New City loop for **30–45 minutes** from empty terrain to **Settlement founded** / `free_play`, without developer docs.
- Use the Q-101 capture form (contract in [[66 - Playtest Kit]] §9):

  ```bash
  GODOT=/home/chris/.local/bin/godot --path godot res://playtest_capture.tscn
  # or the M0 profile:
  GODOT=/home/chris/.local/bin/godot --path godot res://playtest_capture.tscn -- --profile m0
  ```

- The capture must reach the `free_play` stage and record the eight M0 stages (`orient` 0–3, `lumber_camp` 3–8, `farm` 8–14, `road` 14–18, `house` 18–24, `move_in` 24–30, `free_play` 30–35, `ratings` 35–40), `time_to_first_placement_s`, `completion_s`, per-stage friction, and the issue rows.
- Export the JSON, copy it into `docs/playtest/`, then validate and aggregate:

  ```bash
  ./scripts/check_playtest_report.sh
  # or explicitly:
  ./scripts/check_playtest_report.sh docs/playtest --markdown /tmp/q101_summary.md
  ```

  Expect `PLAYTEST_SUMMARY reports=N completed=N issues=N status=ok|partial`. The summarizer accepts both default Q-101 (`route.id="q101"`) and `--profile m0` (`route.id="m0"`) capture exports, including mixed directories; a complete M0 capture reports `PLAYTEST_SUMMARY reports=1 completed=1 issues=N status=ok`. The summarizer is measurement-free; it does not run the route or answer Q-101.

- Then move Q-101 in [[09 - Open Questions]] to **Answered** with the date, mean score, and top issue, and update the M0 status rows.

`scripts/smoke_playtest_m0.sh` validates the **form** (`PLAYTEST_CAPTURE profile=m0 stages=8 checks=18 status=ok friction=1/5/2 marks=2 help=1/2/1`, `M0_PLAYTEST_SMOKE status=ok runs=2 stages=8`, two runs diffed without `captured_at`); it does not play the game. Passing that smoke is not the human session and is **not** accepted as M0.6 evidence.

Therefore this rehearsal reports **PASS WITH CAVEATS**, not an unconditional PASS: the automated gate is green, but M0 acceptance is not complete until that recording exists.

## 9. Reproduction

```bash
# Environment / extension
git rev-parse HEAD
GODOT=/home/chris/.local/bin/godot /home/chris/.local/bin/godot --version
bash scripts/build_godot_ext.sh debug

# M0 list + aggregate
bash scripts/m0_smoke_list.sh
bash scripts/smoke_m0_list.sh
GODOT=/home/chris/.local/bin/godot ./scripts/smoke_m0.sh /tmp/opencode/m0gate_refresh/aggregate

# Rust gate
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace

# Server gate
cargo build --release -q -p townsmith-server
./target/release/townsmith-server --loopback-smoke
./target/release/townsmith-server --resume-smoke
./target/release/townsmith-server --save-load-smoke
./target/release/townsmith-server --placement-smoke
./target/release/townsmith-server --stats --save benchmarks/saves/migration_v1_min.json
./target/release/townsmith-server --verify-all --save benchmarks/saves/migration_v1_min.json

# Goldens + determinism
bash scripts/check_save_goldens.sh
GODOT=/home/chris/.local/bin/godot bash scripts/smoke_world_scene.sh          # run twice, compare checksums
GODOT=/home/chris/.local/bin/godot bash scripts/smoke_mp_world_client.sh      # runs twice internally; run twice externally

# Remaining external item
GODOT=/home/chris/.local/bin/godot ./scripts/smoke_playtest_m0.sh             # form only
./scripts/check_playtest_report.sh                                           # after the recorded session
```

## 10. Related

- [[94 - Vertical Slice M0]] — the M0 contract and definition of done.
- [[97 - M0 Release Note]] — what M0 ships and known gaps.
- [[100 - Manual Test Checklist]] — the human session procedure.
- [[101 - Phase 8 Release Readiness]] — the release-candidate matrix.
- [[66 - Playtest Kit]] — the Q-101 route, capture schema, and summary marker.
- [[09 - Open Questions]] — Q-101.
