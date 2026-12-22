---
title: Playtest Kit
project: Townsmith
status: active
updated: 2026-12-22
tags:
  - townsmith
  - playtest
  - usability
  - phase-1
  - acceptance
---

# 66 — Playtest Kit

> [!info] What this note is
> The kit for the Q-101 human playtest: a 30-minute route through the Phase 1 vertical slice, an observer checklist, timing and performance notes, five rating questions, and a place to record the result. Technical acceptance is already recorded in [[40 - Slice Acceptance Results]]; this kit covers the **human** half.
>
> **M0 handoff:** for the current 30–45 minute M0 First Settlement session, fresh-tester profile setup, `--profile m0` capture export/validation, and the after-session checklist, start with [[playtest/README|M0 playtest handoff]].

> [!warning] One session per tester
> Use a fresh tester who has not read [[65 - Tutorial]] or the rest of this vault. The point of Q-101 is to find where a new player gets stuck, not to confirm that the team can follow its own route.

## 1. Setup

For the current M0 acceptance session, use the fresh-tester profile setup, capture-form launch, stage rows, export/validation commands, and cleanup checklist in [[playtest/README|M0 playtest handoff]]. The commands below remain the shorter Q-101 route.

Run from the worktree that contains the build under test:

```bash
cd /media/Y/repos/Townsmith-playtest

# Build and copy the GDExtension library (debug is fine for a playtest).
./scripts/build_godot_ext.sh release

# Headless bridge/world-scene smoke before a human sits down.
GODOT=/home/chris/.local/bin/godot ./scripts/smoke_world_scene.sh

# Launch the playable world scene.
GODOT=/home/chris/.local/bin/godot ./scripts/run_godot.sh
```

Setup checks before the timer starts:

- [ ] The smoke marker includes `status=ok` (and `tutorial=ok`, `trades=ok`, `starter=ok`).
- [ ] The window opens in **Mayor Mode** at seed 2026; the HUD shows a blueprint, structure, and the tutorial line.
- [ ] `GODOT --version` is recorded; the extension in `godot/bin/` matches this build.
- [ ] No old save is loaded on startup. Do **not** press `F9` until the save/load step; it replaces the current session.
- [ ] Screen recording or screenshots are enabled if the tester consents.

`GODOT` is not on `PATH` everywhere; `/home/chris/.local/bin/godot` is the path used for this kit. Substitute the local binary if the machine differs.

> [!note] Optional session telemetry
> `./scripts/playtest_session.sh` in §5 launches the same scene with the optional recorder and writes the raw JSON and a human-readable skeleton. It does not replace the observer; use it when you want timestamps and state snapshots to correlate with the notes. `run_godot.sh` remains the default launch command.

## 2. The 30-minute route

The route deliberately follows the tutorial order in [[65 - Tutorial]]: starter build, house, industry, utility, service, save/load. Steps are independent in the simulation, so a tester who skips ahead is still valid data — record where they went.

| Time | Segment | Tester does | Observer looks for |
|---:|---|---|---|
| 0–3 | Orient | Read the HUD, pan/rotate, press `F1` to open and close the dashboard | Can they find the map controls and the objective? Do they understand Mayor vs Architect? |
| 3–8 | Starter build | `N` to found a settlement, `B` until the modal names **Cottage**, `R` to rotate, `LMB` to place | Is `B` discoverable? Is the green/red ghost understood? Is the construction site obviously a site? |
| 8–13 | House | `B` to **Longhouse** (or a second Cottage), place it, `RMB` select it to read capacity/rooms/jobs | Do they wait for construction? Do they understand why the house is not usable yet? |
| 13–19 | Industry | Place a **Workshop** and a **Sawmill**, `RMB` each, `I` until the modal says **lumberjack** and **farm** | Do they connect jobs to buildings? Do they find `I` without being told? |
| 19–22 | Utility | Place a **Market** (or reuse a job-slot building), `RMB`, `U` once for **water** | Is the well/water site visible? Do they see supply change in the HUD? |
| 22–25 | Service | Select a job-slot building, `K` once for **school** | Do they understand that a service is attached after construction, not a separate building type? |
| 25–29 | Save/load | `F5`, read the modal, `F9`, compare placement/site counts and the tutorial line | Do they trust the save? Is the load modal readable? Does anything visibly disappear? |
| 29–30 | Ratings | Answer the five questions in §6 | Note hesitation and the words they use, not just the score. |

> [!tip] If a site stalls
> Construction advances in 0.25 s ticks. A stalled site is usually crew or materials: `C` restores the crew pool and `V` adds 10,000 L of materials. Record that the tester needed this, and how they discovered it.

> [!note] Architect view is read-only in this slice
> `Enter` opens the selected building at its door; `M` or `Esc` returns to Mayor. Voxel editing happens in the separate editor scene, not here. Tell the observer, not the tester. If the tester expects to build voxel by voxel in-world, that is a finding.

## 3. Observer checklist

Record a timestamp for every item. Do not coach unless the tester has been stuck for two minutes; log the stuck moment either way.

### Controls (confirmed in the current build)

| Input | Action |
|---|---|
| `WASD` | Pan the Mayor camera |
| `Q` / `E` | Rotate the camera |
| Mouse wheel | Zoom |
| `R` | Rotate the placement 90° |
| `X` / `Z` | Raise / lower the placement target |
| `LMB` | Place at the target (24 m ahead) |
| `RMB` | Select a placed building |
| `N` | Found a settlement |
| `Enter` | Enter the selected building (read-only architect view) |
| `M` / `Esc` | Return to Mayor / release the mouse |
| `B` | Cycle the available starter buildings |
| `I` | Cycle industry: lumberjack → farm → hunt → off |
| `U` | Cycle utility: water → power → off |
| `K` | Cycle service: school → clinic → fire → police → off |
| `C` | Toggle the construction crew (0 / 4) |
| `T` | Cycle tax policy |
| `L` | Borrow 50,000 |
| `Y` | Research the next technology |
| `V` | Add 10,000 L of construction materials |
| `F1` | Toggle the dashboard |
| `F5` / `F9` | Save / load the world |
| `G` / `H` | Road mode / lot mode |
| `Delete` | Clear all placements (destructive; do not use during a scored run) |

### During the run

- [ ] First action after spawn: what did they try first, and why?
- [ ] Did they find `B` before placing, or place the default blueprint first?
- [ ] Did they notice the red/green ghost and the target cell?
- [ ] Did they understand the construction phase and trade label (`Foundation · Mason 42%`)?
- [ ] Did they use `RMB` to inspect a building, or only place?
- [ ] Did they connect `I`, `U`, and `K` to the selected building?
- [ ] Did the tutorial line (`Tutorial: n/5 · …`) influence the next action?
- [ ] Did the HUD's industry/utility/service/traffic lines change in a way they noticed?
- [ ] At the save step, did they expect a file picker, a toast, or something else?
- [ ] After `F9`, did they verify anything, or assume it worked?

### Always log

- Exact modal text when something failed or surprised them.
- Time lost to a single blocker.
- Any UI overlap, clipping, unreadable text, or missing cursor.
- Any stall, hitch, or freeze, with the action that triggered it.
- Quotes in the tester's own words; paraphrase only when necessary.

## 4. Timing and performance notes

This is a **functional walkthrough**, not a benchmark. Do not compare its frame times with [[15 - Benchmarks]], [[23 - City Rendering Benchmark]], or [[39 - Slice House Benchmark]].

Record:

| Item | Value |
|---|---|
| Hardware (CPU / GPU / RAM) | |
| OS and Godot version | |
| Resolution / window mode / vsync | |
| Input device | |
| Locale (EN / DE) | |
| Build commit (`git rev-parse --short HEAD`) | |

Watch for:

- Hitches longer than ~250 ms on placement, construction completion, save, or load.
- Terrain stream-in or mesh pop when panning quickly.
- Frame rate collapse after several buildings; note the placement count.
- Construction that never completes; check crew and materials before calling it a bug.
- Save/load that changes placement, road, lot, settlement, or construction counts. The load modal reports the rebuilt count; a mismatch is a real failure.

The recorded technical baseline is 21 houses at 6,195 FPS average / 4,484 1% low on an RTX 4080 at 1080p ([[40 - Slice Acceptance Results]]). That number is context, not a target for this test.

## 5. Session telemetry

The recorder is a probe node in `godot/world_placement.tscn` (`godot/playtest_probe.gd`). It is **inert unless the scene is launched with `--playtest`**: normal runs, benchmarks, and the existing `smoke_world_scene.sh` are unchanged. It records timestamps and coarse state so the observer can correlate notes with the session; it does not interpret, score, or replace the human observer.

Launch through the wrapper:

```bash
GODOT=/home/chris/.local/bin/godot ./scripts/playtest_session.sh ./playtest_sessions/tester-01
```

The optional argument is the output directory. Without it, the wrapper writes to `playtest_sessions/<UTC timestamp>/`, which is gitignored. The wrapper builds `godot/bin/libtownsmith_core.so` when it is missing, imports the project when `.godot/` is absent, and launches:

```bash
"$GODOT" --path godot res://world_placement.tscn -- --playtest --playtest-out <session-dir>/playtest_session.json
```

To launch the probe directly without the wrapper:

```bash
/home/chris/.local/bin/godot --path godot res://world_placement.tscn -- --playtest
```

The direct form writes only `user://playtest_session.json` (on Linux, under `~/.local/share/godot/app_userdata/Townsmith Phase 0/`). On quit, the probe prints a one-line marker:

```text
PLAYTEST_PROBE status=ok events=184 duration_s=1802.41 snapshots=181 json="…/playtest_session.json"
```

On a normal exit the wrapper writes three files next to each other:

| File | Contents |
|---|---|
| `playtest_session.json` | Raw machine-readable session: events, snapshots, metadata. |
| `playtest_session.md` | Human-readable skeleton with the five rating questions, control-usage counts, end state, and the top-three issue fields. |
| `godot.log` | Console output, including the probe marker and engine warnings. |

### JSON fields

| Field | Meaning |
|---|---|
| `schema` | Probe schema version (`1`). |
| `status` | `ok` when the session was written and read back; `failed` otherwise. |
| `started_at` / `ended_at` | UTC ISO 8601 timestamps. |
| `duration_s` | Monotonic session duration in seconds. |
| `godot_version` | Engine version string. |
| `seed` | World seed from the scene (`2026`). |
| `window_size` | `{width, height}` in pixels; falls back to the project viewport in headless mode. |
| `smoke` | `true` only for the headless probe smoke. |
| `events[]` | Every non-echo key/mouse press and release. |
| `snapshots[]` | State at start, every 10 s, and on exit. |

Each `events[]` entry has `t_s` (monotonic seconds since launch), `type` (`key` or `mouse`), `key` (label such as `W`, `LMB`, `Escape`), `pressed`, and `action` (the control name from §3; empty for an unmapped key). Key events also carry `shift`; the `N` action becomes `clear_settlements` when Shift is held.

Each `snapshots[]` entry has `t_s`, `mode`, `selected_id`, `placements`, `construction_sites`, `construction_active`, `construction_completed`, `construction_stalled`, `population`, `completed_buildings`, `dashboard_visible`, and `materialization_visible`. Snapshot cadence is 10 s in a human session (0.5 s in the smoke). The final snapshot is taken on exit.

> [!warning] Local recordings only
> The JSON contains keystrokes (the world scene has no text fields today), timestamps, and coarse game state. It does **not** contain names, tester identity, clipboard contents, window titles, network data, or OS user data. It is written to `user://` and the chosen output directory only; nothing is uploaded.
>
> Keep `playtest_session.json`, `playtest_session.md`, `godot.log`, and the `playtest_sessions/` directory out of git. Share a recording with the tester's consent, and prefer the derived notes over raw keystrokes when sharing outside the team.

### JSON summary for the session wrappers

Both wrappers accept `--json` for machine-readable runs; the default text output is unchanged.

```bash
GODOT=/home/chris/.local/bin/godot ./scripts/playtest_session.sh --json --smoke ./playtest_sessions/tester-01
GODOT=/home/chris/.local/bin/godot ./scripts/full_playtest_session.sh --json --smoke ./full_playtest_sessions/tester-01
```

`playtest_session.sh --json` prints exactly one compact JSON object on stdout when the session ends; the Godot/probe output goes to stderr and `godot.log` instead. The object has `schema`, `tool`, `status`, `dir`, `duration_s`, `events`, `snapshots`, and `probes[]` (one entry per probe with `name`, `status`, `marker`, `duration_s`, `events`, and `snapshots`). Missing probe metrics are `null`, not omitted.

`full_playtest_session.sh --json` aggregates both halves into one object with `dir`, `schema`, `tool`, `status` (`ok`, `world_failed`, or `editor_failed`, matching the text marker), `duration_s` (the sum of recorded session durations), and `sessions[]`: the world entry carries the probe counts, and the editor entry carries `actions` plus its recorded `duration_s`. A session that did not run has `status: "skipped"`.

Failures keep the wrapper's exit code and print a bounded object with `status: "error"`, `step` (`arguments`, `launch`, `probe`, `collect`, `report`, `world`, or `editor`), a stable `code` (for example `duplicate_json`, `godot_missing`, `probe_failed`, or `editor_failed`), and a one-line `message` (at most 200 characters). With `--json` or `--self-test`, argument parsing is strict: a duplicate flag, `--json=VALUE`, an unknown flag, or an extra positional exits 2 with a bounded message.

The self-tests are deterministic, use a fake Godot in a temp directory, and never write the workspace:

```bash
bash scripts/playtest_session.sh --self-test       # PLAYTEST_SESSION_JSON_SELFTEST cases=10 status=ok
bash scripts/full_playtest_session.sh --self-test   # FULL_PLAYTEST_SESSION_JSON_SELFTEST cases=9 status=ok
```

### Probe smoke

```bash
GODOT=/home/chris/.local/bin/godot ./scripts/smoke_playtest_probe.sh
```

This runs `world_placement.tscn` headless for about 3 s with `--playtest-smoke`, no input, and a temporary output file. It fails unless the `PLAYTEST_PROBE status=ok` marker is present and the fresh JSON has `status`, `events`, and a non-empty `snapshots` array with the expected fields. It prints `PLAYTEST_PROBE_SMOKE status=ok …` on success and leaves the full world-scene smoke untouched.

## 6. Five rating questions

Ask after the save/load step, before discussing anything. Use a 1–5 scale: **1 = strongly disagree, 5 = strongly agree**. Add one line of “why” for any score of 1–2 or 5.

| # | Question | Score (1–5) | Why / quote |
|---|---|---:|---|
| R1 | I always knew what to do next. | | |
| R2 | Placing a building and watching it get constructed felt clear and responsive. | | |
| R3 | I understood how industry, utilities, and services changed the city. | | |
| R4 | Saving and loading gave me confidence that nothing was lost. | | |
| R5 | I would play another 30 minutes without a guide. | | |

Optional single question at the end: **What is the one thing you would fix first?**

## 7. Top-three usability issue template

Rank by severity and frequency, not by how easy the fix is. Use one block per issue.

| Rank | Route step | Issue in one line | Severity | Evidence |
|---:|---|---|---|---|
| 1 | | | blocker / major / minor | |
| 2 | | | blocker / major / minor | |
| 3 | | | blocker / major / minor | |

### Issue 1

- **Title:**
- **Route step and timestamp:**
- **What the tester did:**
- **What they expected:**
- **What happened:**
- **Repro (exact keys/clicks):**
- **Severity:** blocker / major / minor
- **Evidence:** screenshot, recording, modal text, or HUD line
- **Suspected cause:**
- **Suggested fix (one line):**
- **Owner / follow-up:**

### Issue 2

- **Title:**
- **Route step and timestamp:**
- **What the tester did:**
- **What they expected:**
- **What happened:**
- **Repro (exact keys/clicks):**
- **Severity:** blocker / major / minor
- **Evidence:**
- **Suspected cause:**
- **Suggested fix (one line):**
- **Owner / follow-up:**

### Issue 3

- **Title:**
- **Route step and timestamp:**
- **What the tester did:**
- **What they expected:**
- **What happened:**
- **Repro (exact keys/clicks):**
- **Severity:** blocker / major / minor
- **Evidence:**
- **Suspected cause:**
- **Suggested fix (one line):**
- **Owner / follow-up:**

Severity guide:

- **Blocker:** the tester cannot continue the route without help.
- **Major:** the tester continues but misunderstands a core system or loses work.
- **Minor:** friction, wording, or polish; the route still completes.

## 8. Recording the Q-101 result

Copy this section into the run record, or fill it in place. Keep the raw notes; do not clean them up before the team reads them.

### Run metadata

| Field | Value |
|---|---|
| Date | |
| Tester (name or ID) | |
| Prior Townsmith experience | none / some / team member |
| Observer | |
| Build commit | |
| Godot version | |
| Hardware | |
| Locale | |
| Session length | |

### Route completion

| Segment | Completed? | Minutes | Notes |
|---|---|---:|---|
| Orient | yes / no | | |
| Starter build | yes / no | | |
| House | yes / no | | |
| Industry | yes / no | | |
| Utility | yes / no | | |
| Service | yes / no | | |
| Save/load | yes / no | | |
| Ratings | yes / no | | |

### Result

| Field | Value |
|---|---|
| R1–R5 scores | |
| Mean score | |
| Top issue | |
| Second issue | |
| Third issue | |
| Session verdict | pass / pass with issues / fail |
| Q-101 answered? | yes / no |

**Verdict note (two or three sentences):**

```text
```

**What the tester said at the end:**

```text
```

### Closing the loop

1. Add the three issues above (or link the filed issues) to the team backlog.
2. Export each capture (§9), then run `./scripts/check_playtest_report.sh` and paste the `PLAYTEST_SUMMARY …` marker and aggregate into the run note. The summary supports the record; it does not replace the observer's verdict.
3. Move Q-101 to **Answered** in [[09 - Open Questions]] with the date, the mean score, and the top issue; add an ADR only if the finding changes a decision.
4. Update [[40 - Slice Acceptance Results]]: the technical result does not change, but the slice is only fully accepted once Q-101 is answered.
5. Update [[00 - Start Here]] status and next actions.
6. If a finding invalidates the tutorial order or wording, update [[65 - Tutorial]] in the same PR.
7. Keep this file as the template; add each run as a dated section or a linked run note, not by overwriting the template.

## 9. Standalone capture form

`godot/playtest_capture.tscn` is an observer-only form for the route in §2. It is a separate scene: it does **not** load the world scene, read game state, or call the Rust extension. Use it beside the running game window to time the segments, record the tester metadata and three issue rows, and export one structured JSON file.

```bash
# Build the extension only if godot/bin is empty (the form does not use it).
GODOT=/home/chris/.local/bin/godot ./scripts/build_godot_ext.sh debug

# Launch the form (windowed).
GODOT=/home/chris/.local/bin/godot --path godot res://playtest_capture.tscn

# Or write to a chosen path when exporting.
GODOT=/home/chris/.local/bin/godot --path godot res://playtest_capture.tscn -- \
	--output /path/to/q101_capture.json
```

The form does not start the game. Keep `./scripts/playtest_session.sh` (or `run_godot.sh`) in the other window for the actual route.

### Using it

- **Timer:** `F5` starts, pauses, and resumes; the reset button clears the timer only. Elapsed time is monotonic session time, not wall-clock.
- **Stages:** tick a segment when the tester finishes it, or press `F6` to mark the current segment complete and advance. A tick records the elapsed time at that moment. Stages can be ticked out of order; the JSON keeps the canonical route order and each stage's `complete` / `completed_at_s`.
- **Fields:** tester name/ID, prior experience, build commit, seed, hardware, display, and FPS notes. These are free text; nothing is auto-detected.
- **Issues:** three rows with area, severity (`low`, `medium`, `high`), a one-line description, and a reproducible yes/no. A row with an empty description is ignored; high severity is accepted.
- **Export:** `F7` or **Export JSON**; `F8` or **Copy summary** copies a plain-text summary to the clipboard (disabled headless).
- **Default output:** `user://q101_playtest_<YYYYMMDDTHHMMSSZ>.json` (on Linux, under `~/.local/share/godot/app_userdata/Townsmith Phase 0/`). `--output` overrides it.

### Export schema

`schema` is `1`; `suite` is `q101_playtest_capture` for both the default Q-101 and `--profile m0` capture routes.

| Field | Meaning |
|---|---|
| `schema`, `suite`, `generated_by` | Format version and producer (`1`, `q101_playtest_capture`, `playtest_capture`). |
| `profile`, `route_id` | Capture profile/route (`q101` default or `m0`). |
| `status` | `ok` when the tester name is present and at least one stage is complete; otherwise `partial`. |
| `captured_at` | UTC ISO 8601 wall-clock timestamp. This is the **only** wall-clock field in the payload. |
| `smoke` | `true` only for the headless smoke. |
| `engine_version` | Godot version string of the running engine. |
| `route` | `id` (`q101` default, `m0` with `--profile m0`), title, source doc, `total_minutes` (30 Q-101, 40 M0), `stages_total` (8). |
| `tester` | `name`, `experience`, `build`, `seed`, `hardware`, `display`, `fps_notes` as entered. |
| `timer` | `started`, `running`, `elapsed_s`, `route_minutes`. |
| `stages_completed`, `stages_total` | Completion counts. |
| `stages[]` | One entry per route stage: `index`, `id`, `label`, `target_start_min`, `target_end_min`, `complete`, `completed_at_s` (null when incomplete). |
| `friction[]` | Per completed stage: `stage`, `value` (`smooth`/`ok`/`stuck`), `at_s`, and a bounded 160-character `note`. Default `ok`. |
| `friction_marks[]` | Live `F11` presses: `stage`, `value="stuck"`, `at_s`, `note="live marker"`. Append-only; does not break the one-entry-per-stage `friction[]` contract. |
| `help_use` | Observed help counters: `hints_shown`, `help_opened`, `slot_switches`, each with a `*_first_at_s` timestamp or null. |
| `time_to_first_placement_s` | Seconds from capture start to the `lumber_camp` stage in the M0 profile (null outside M0). |
| `completion_s` | Seconds to the `free_play` stage, or the capture end when it was not reached. |
| `issues[]` | Only rows with a non-empty description: `row` (1–3), `area`, `severity`, `description`, `reproducible`. |
| `notes` | Free observer notes. |
| `validation` | `complete` (bool), `warnings[]` (`tester_name_missing`, `no_completed_stage`), and the policy text. |
| `limits` | Short reminder that this is an observer aid, not an automated test. |

### Partial-report policy

An export never blocks on missing content. An empty tester name adds `tester_name_missing`; zero completed stages adds `no_completed_stage`. Both set `status` to `partial` and are visible in the UI and in `validation.warnings`, but the file is still written so an interrupted or partial session can be kept. Only I/O or schema failures fail the export.

### Summarizing exports

`./scripts/check_playtest_report.sh` validates and aggregates capture exports with `scripts/summarize_playtest.py` (stdlib Python; no Godot, no display). Both default Q-101 captures (`route.id="q101"`) and `--profile m0` captures (`route.id="m0"`, 40-minute route) are accepted; Q-101-only output keeps the original Q-101 headings and JSON shape, while M0 or mixed runs label the route set and keep M0 stages in M0 order. With no arguments it reads every `*.json` in `docs/playtest/`; otherwise it accepts report paths, `--markdown PATH`, `--json`, and `--self-test`. The wrapper parses `--json` as a strict single-line stdout mode (see below); `--markdown` and `--self-test` are forwarded to the Python tool:

```bash
# Default: every *.json in docs/playtest/
./scripts/check_playtest_report.sh

# One export, with a derived Markdown summary
./scripts/check_playtest_report.sh path/to/q101_capture.json \
	--markdown /tmp/q101_summary.md

# One export, compact deterministic JSON on stdout
./scripts/check_playtest_report.sh path/to/q101_capture.json --json

# Exports stay in user:// until copied out:
mkdir -p docs/playtest
cp ~/.local/share/godot/app_userdata/"Townsmith Phase 0"/q101_playtest_*.json \
	docs/playtest/
```

`PLAYTEST_DIR` overrides the report directory; `PLAYTEST_MD` and `PLAYTEST_JSON` write the derived outputs when the wrapper runs without arguments. `PLAYTEST_JSON` and `scripts/summarize_playtest.py --json PATH` remain the file-output forms. Keep `summary.json` outside the report directory: the summarizer rejects its own aggregate when it finds it as input.

A successful run ends with the machine-readable marker:

```text
PLAYTEST_SUMMARY reports=2 completed=1 issues=3 status=partial
```

| Field | Meaning |
|---|---|
| `reports` | Valid capture files read. A directory expands to its sorted `*.json` files; arguments and files are de-duplicated. |
| `completed` | Reports with `validation.complete` true and every route stage complete. |
| `issues` | Non-empty issue rows across reports. A row with a blank description is ignored and counted separately, matching the form. |
| `status` | `ok` only when every report is complete; `partial` when any report has a validation warning or an incomplete stage. |

Aggregation semantics:

- The text output has one row per report (tester, build, seed, hardware, stages, elapsed, issue count, status), then stage completion (`completed/reports` per segment), warnings by code, issues by severity and area, and the top five issues grouped by identical description. A grouped issue keeps its highest severity and its reproducible count.
- Elapsed total/mean/min/max are over reports, not route segments. Per-report detail keeps the source path, warnings, notes, and issue rows.
- The file JSON output (`summarize_playtest.py --json PATH` or `PLAYTEST_JSON`) carries the same numbers in a fixed report order (argument order, or sorted filenames for a directory) with sorted keys, so repeated runs over unchanged files are byte-identical.
- The wrapper `--json` stdout summary carries the same numbers as one compact, key-sorted JSON object on a single line (`check_schema: 1`, `tool: "check_playtest_report"`, `status`, `passed`, `failed`, `marker`, `errors`, `totals`, `stages`, `warnings`, `issues_by_severity`, `issues_by_area`, `top_issues`, `reports`, plus `routes` for M0/mixed runs). `status` is `ok` or `partial`; `passed` is `true` and `failed` is `false` for both valid statuses because the checker exits 0. `reports[]` keeps each report's `source` path, route, stages, warnings, issues, and counts.

```bash
./scripts/check_playtest_report.sh path/to/q101_capture.json --json
# {"check_schema":1,"errors":[],"failed":false,...,"marker":"PLAYTEST_SUMMARY reports=1 completed=1 issues=2 status=ok","passed":true,...,"status":"ok","tool":"check_playtest_report",...}
```

Malformed input is a hard failure: an unreadable file, invalid JSON, a missing schema field, an unsupported `schema`/`format_version`, an unsupported `route.id`, disagreeing counters, or an aggregate passed as input prints one line and exits 2, with no marker:

```text
PLAYTEST_SUMMARY_ERROR /path/to/q101_capture.json: invalid JSON at line 1 column 2: …
```

Fix or remove the offending file. A valid partial report is not an error: it still aggregates, with `status=partial`. With no reports at all, the wrapper prints its usage and exits 2.

With `--json`, an invalid report, missing path, empty report directory, or CLI error prints one bounded deterministic JSON error object on stdout and still exits 2 (the stderr `PLAYTEST_SUMMARY_ERROR` line is preserved for report errors):

```json
{"check_schema":1,"code":"invalid_report","error":"invalid JSON at line 1 column 2: Expecting property name enclosed in double quotes","failed":true,"marker":"","passed":false,"path":"/path/to/q101_capture.json","status":"error","tool":"check_playtest_report"}
```

| Error field | Meaning |
|---|---|
| `status` | Always `error`; `passed: false`, `failed: true`, `marker: ""`. |
| `code` | Stable failure token: `invalid_report` for validation/read errors; CLI codes `invalid_json_value`, `duplicate_json`, `unknown_option`, `unexpected_positional`, `no_reports`, `duplicate_self_test`, `duplicate_markdown`, `missing_markdown_value`, or `invalid_argument`. |
| `path` | Report path or label (for CLI errors `arguments`), collapsed to one line and bounded to 240 characters. |
| `error` | One-line diagnostic, bounded to 512 characters; longer text ends in `...`. |

`--json` is strict and order-independent: `--json=VALUE` is rejected, at most one `--json` is accepted, unknown flags and stray positionals (for example with `--self-test`) exit 2, and malformed `--json=VALUE` errors still emit the JSON error object when JSON was implied. Report paths, `--json`, and `--markdown PATH` may be given in any order; with no report paths `--json` reads `PLAYTEST_DIR` / `docs/playtest`. Without `--json`, the default text output, markers, exit codes, and `--self-test` behavior are byte-for-byte unchanged. Exit codes are `0` when reports are read (`status=ok` or `partial`), `1` is not used by this tool, and `2` for malformed input, usage errors, or unwritable outputs.

`--self-test` runs the built-in complete/partial/malformed/version/multi-report/Q-101/M0/mixed-route fixtures plus deterministic wrapper JSON fixtures (success, partial, invalid, missing, strict flags, bounded errors, and unchanged text) and prints `PLAYTEST_SUMMARY_SELFTEST cases=27 status=ok`. `--self-test --json` prints the same result as one compact JSON object (`{"cases":27,"status":"ok","wrapper_cases":10}`).

> [!warning] A summary is not a playtest
> The summarizer only counts what an observer already recorded. It does not run the route, score R1–R5, or answer Q-101; a human must still run the session in §2 and write the record in §8. Q-101 stays open in [[09 - Open Questions]] until that record exists.

### Capture smoke

The M0 profile smoke prints `PLAYTEST_CAPTURE profile=m0 stages=8 checks=18 status=ok friction=1/5/2 marks=2 help=1/2/1` and pins the friction list order/keys/values, live marks, help counters, note clipping, and both timing fields across two identical runs.

`F11` (not `F8`, which is the construction clock) records a live friction mark for the stage being timed and sets that stage's friction to `stuck`. The capture form exposes +/− counters for hints shown, help opened, and slot switches so an observer can log help use without editing JSON.

### Campaign performance probe (evidence only)

`scripts/smoke_campaign_perf.sh` runs `world_placement.tscn -- --campaign-perf-smoke` headless, samples `Performance.TIME_PROCESS` over 240 frames after the first tutorial state, and prints one line:

```text
CAMPAIGN_PERF frames=240 avg_ms=<x.xxx> p95_ms=<x.xxx> status=ok checks=<n>
```

It is evidence for a playtest report, not a CI gate: headless timing is not a render measurement and varies by machine.

### Ranking findings (triage)

`scripts/playtest_triage.py` reads one or more Q-101 captures (or a directory)
and prints a deterministic table grouped by severity, category, and route:

```bash
./scripts/playtest_triage.py docs/playtest/q101_capture.json
./scripts/playtest_triage.py docs/playtest/ --fail-on blocker --fail-on major
./scripts/playtest_triage.py --self-test
```

Ranking, owner mapping, and normalization:

- Severity normalizes to `blocker` / `major` / `minor` / `note`
  (`high|critical|blocker`, `medium|major`, `low|minor`, `note|info`). This is
  a ranking convenience, not a redefinition of the five-point guide in
  [[100 - Manual Test Checklist]].
- Category is derived from the issue `area` plus description keywords (first
  rule wins), with owners `tech`, `perf`, `audio`, `ui`, `content`, or `design`.
- Rows sort by severity, category, route, then first stage index; the JSON view
  uses the same order and byte-identical output for unchanged input.
- `--fail-on` exits 1 when a matching finding exists, so a capture review can
  gate a build without a human reading the table first.

`PLAYTEST_TRIAGE_SELFTEST status=ok cases=11` covers ordering, counts, owner
mapping, Markdown/JSON agreement, determinism, malformed input, and the
fail-on exit codes. Like the summarizer, this is a reading aid: the human
record in §8 is still the source of truth.

### Capture smoke

```bash
GODOT=/home/chris/.local/bin/godot ./scripts/smoke_playtest_capture.sh
```

The smoke runs headless with `--smoke --output <tmp>`, requires no display or input, checks the stage list, timer transitions, empty-row ignore / high-severity accept, the export schema, and the marker:

```text
PLAYTEST_CAPTURE status=ok stages=8 completed=8 issues=2 report=ok export=…
```

It then runs the scene a second time and compares the two payloads with `captured_at` removed. The deterministic core must match exactly.

> [!warning] Observer tool only
> This form does not automate the playtest, drive the game, capture keystrokes or game state, time frames, or decide severity. Use §5 telemetry when you need machine timestamps and state snapshots, and keep the human findings in the JSON/Markdown record. Recordings stay local; share only with consent.

## 10. Limits

- One 30-minute session cannot cover multiplayer, localization switching, or the standalone editor.
- The route uses Wood-age starters only; later ages are out of scope.
- Architect view is read-only here, so the test does not measure voxel authoring usability.
- Construction timing in the scene is compressed for play; do not infer the Phase 4 economy balance from it.
- Observer notes are subjective; the scores are a signal, not a statistical result.


> [!note] M0 profile (2026-12-05)
> `playtest_capture.tscn -- --profile m0` uses the eight-stage M0 First Settlement route from [[94 - Vertical Slice M0]] (40 minutes) and writes `profile`/`route_id` into the report. The default Q-101 route, schema, and marker are unchanged; `scripts/smoke_playtest_m0.sh` covers the M0 form, and `scripts/summarize_playtest.py` accepts both `q101` and `m0` reports in one aggregate.
