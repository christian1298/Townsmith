---
title: M0 Playtest Handoff
project: Townsmith
status: active
updated: 2026-12-21
tags:
  - townsmith
  - playtest
  - m0
  - q-101
  - handoff
---

# M0 Playtest Handoff

> [!important] The one remaining M0 acceptance item
> M0.6 and [[09 - Open Questions]] Q-101 stay open until a fresh tester completes one recorded **30–45 minute** M0 First Settlement session. The automated gate is green, but a passing smoke or a form-only capture is **not** human playtest evidence. This runbook is the short, self-contained procedure for a tester and observer; the design context is [[94 - Vertical Slice M0]], [[66 - Playtest Kit]], and [[108 - M0 Gate Evidence]] §8.

## 1. What "pass" means

A **fresh tester** (someone who has not read [[65 - Tutorial]], this vault, or developer docs) starts from empty terrain with **New City**, plays without coaching for 30–45 minutes, and reaches **free_play / Settlement founded** (the five derived objectives complete and population reaches 10). The observer records the eight M0 capture stages, per-stage friction, timing (`time_to_first_placement_s`, `completion_s`), help use, three issue rows, and the five rating questions ([[66 - Playtest Kit]] §6) with one-line reasons. A complete M0 capture JSON, the written observer verdict, and the top-three issues are the evidence; the form itself only records what the observer observed.

Do not mark Q-101 answered or M0.6 complete from a smoke, a partial form, or a session that needed developer docs. The verdict is **pass / pass with issues / fail** per [[66 - Playtest Kit]] §8.

## 2. Before the session (observer prep)

- [ ] Confirm the tester is fresh to Townsmith and has not read the tutorial or vault; ask about prior Townsmith experience for the `experience` field.
- [ ] Get consent for the session and for optional screen recording/screenshots. Recording is local only and can be stopped at any time; never upload it.
- [ ] Schedule 45–60 minutes: 30–45 minutes of play plus setup, ratings, and notes.
- [ ] Record build commit, Godot version, hardware, display/window mode, input device, and locale. On this workstation:

```bash
cd /media/Y/repos/Townsmith-feat/m0-playtest-handoff   # or the checkout under test
git rev-parse --short HEAD
/home/chris/.local/bin/godot --version
GODOT=/home/chris/.local/bin/godot ./scripts/smoke_m0.sh
```

`smoke_m0.sh` should end with `M0_SMOKE status=ok smokes=17`. The M0 form smoke is also form-only:

```bash
GODOT=/home/chris/.local/bin/godot ./scripts/smoke_playtest_m0.sh
# ends with: M0_PLAYTEST_SMOKE status=ok runs=2 stages=8
```

`smoke_playtest_m0.sh` runs the form headless twice (`--smoke --profile m0`), validates the schema/stages/determinism, and prints `PLAYTEST_CAPTURE profile=m0 stages=8 checks=18 status=ok friction=1/5/2 marks=2 help=1/2/1`. It does **not** play the game or constitute M0.6 evidence. `--headless` is for that smoke only; never launch a human session headless.

- [ ] Read [[66 - Playtest Kit]] §3 (observer checklist), §6 (ratings), and §8 (run record). Keep the game window in front of the tester; the capture form is a separate observer window.
- [ ] As the observer, do **not** coach for the first two minutes. Let the tester discover the HUD and controls; log first actions and hesitations.

## 3. Clean profile and protecting default saves

The game's settings profile is selected by the **user argument** `--profile <id>` (everything after `--`) or the `TOWNSMITH_PROFILE` environment variable; the flag wins. Ids are lowercased and sanitized to `[a-z0-9_-]{1,32}`; invalid ids such as `../evil` fall back to `default`. A named profile isolates only these files under `user://profiles/<id>/`:

```text
settings.cfg
input_bindings.cfg
editor_prefs.cfg
onboarding.cfg
first_hour.cfg
```

`default` keeps the legacy `user://settings.cfg` and sibling files. A named profile starts from built-in defaults and creates its directory lazily on the first save. **Saves and save slots are not profile-scoped** — they are global under `user://world_placement/slots/` (`slot-1.json` … `slot-3.json` plus sidecars and `world.json` fallback). On this Linux workstation `user://` resolves to:

```text
~/.local/share/godot/app_userdata/Townsmith Phase 0/
```

To give the tester a clean profile without touching existing default saves, use a named profile **and** move the existing saves aside for the session:

```bash
USERDATA="$HOME/.local/share/godot/app_userdata/Townsmith Phase 0"
BACKUP="/tmp/townsmith-m0-saves-$(date +%Y%m%dT%H%M%S)"
if [ -d "$USERDATA/world_placement" ]; then
  mv "$USERDATA/world_placement" "$BACKUP"
fi
```

Launch the **normal game** (not `./run.sh world`, which opens a sandbox without the New City campaign, founding marker, or objectives):

```bash
GODOT=/home/chris/.local/bin/godot ./run.sh -- --profile m0-tester
# equivalent env form:
TOWNSMITH_PROFILE=m0-tester GODOT=/home/chris/.local/bin/godot ./run.sh
```

The tester starts at the main menu and chooses **New City**. If you only need a clean slot and already confirmed slot 3 is empty, `./run.sh -- --profile m0-tester --slot 3` makes New City write slot 3; moving `world_placement` aside is the only way to hide old Continue entries and guarantee no existing save is overwritten. After the session restore the original saves:

```bash
if [ -d "$USERDATA/world_placement" ]; then
  mv "$USERDATA/world_placement" "${BACKUP}.tester-save"
fi
if [ -d "$BACKUP" ]; then
  mv "$BACKUP" "$USERDATA/world_placement"
fi
```

## 4. Launch the M0 capture form

Open the observer-only form in a second window beside the running game:

```bash
GODOT=/home/chris/.local/bin/godot
"$GODOT" --path godot res://playtest_capture.tscn -- --profile m0
```

To write directly into the repository, add an explicit absolute output path:

```bash
"$GODOT" --path godot res://playtest_capture.tscn -- --profile m0 \
  --output "$PWD/docs/playtest/q101_m0_$(date +%Y%m%d).json"
```

> [!note] Two different profiles
> The capture form's `--profile m0` selects the **eight-stage M0 capture route** (40-minute target, `route.id=m0`). It is not the game's settings profile. The game's `--profile m0-tester` (or `TOWNSMITH_PROFILE`) on `./run.sh` is the separate settings-profile switch described above.

The form does not load the world scene, read game state, or call the Rust extension. `F5` starts/pauses/resumes the capture timer; `F6` marks the current stage complete and advances; `F7` exports JSON; `F8` copies a plain-text summary to the clipboard; `F11` marks the current stage `stuck` live and focuses its note field. Keep the form focused only when you press these keys; otherwise leave focus on the game so the tester's input goes to Townsmith.

## 5. M0 stage rows and what to record

M0 stages are observer checkpoints, not a scripted tutorial. Tick each row when the tester finishes it; stages can be ticked out of order, and the JSON keeps canonical route order.

| Stage id | Target | Tester finishes / checkpoints |
|---|---|---|
| `orient` | 0–3 min | First look at HUD/objective panel; camera/movement controls; understands Mayor vs Architect and the founding marker. |
| `lumber_camp` | 3–8 min | Places the starter job building and adds a lumberjack site (`I` on a completed job building). |
| `farm` | 8–14 min | Adds a farm site (`I` again / next trade) and sees it connect to the settlement. |
| `road` | 14–18 min | Draws a road connecting the settlement (`G`, start and end cells). |
| `house` | 18–24 min | Places the starter house and starts/waits for construction. |
| `move_in` | 24–30 min | First residents move in; utility/service steps and objectives advance toward population 10. |
| `free_play` | 30–35 min | **Settlement founded — free play unlocked** (tutorial complete + 10 residents). This is the pass gate. |
| `ratings` | 35–40 min | Ask the five R1–R5 questions ([[66 - Playtest Kit]] §6) before discussing fixes. |

For every stage:

- Set **friction** to `smooth`, `ok` (default), or `stuck`, and attach an optional one-line note (trimmed to 160 characters). `F11` appends a live stuck mark and sets that stage to `stuck`.
- Tally **help use** with the `+`/`−` counters when the tester is shown a hint (`hints_shown`), opens the controls overlay (`?`/F12, `help_opened`), or switches save slot (`slot_switches`). A corrected `−` clears a stale first-use timestamp.
- Record **tester fields**: name/ID (use initials or a tester ID), prior experience (`none`/`some`/`team_member`), build commit, seed (`2026`), hardware, display, and FPS/friction notes.
- Fill up to three **issue rows**: area (`orient`, `lumber_camp`, `farm`, `road`, `house`, `move_in`, `free_play`, `ratings`, or `other`), severity (`low`/`medium`/`high`), one-line description, and reproducible yes/no. Rows with an empty description are ignored; the strongest severity is accepted.
- The capture schema has **no separate R1–R5 score fields**. Enter the scores and one-line reasons in **Free notes** (or the [[66 - Playtest Kit]] §8 run record) and keep the notes with the exported JSON.

A tester name plus at least one completed stage produces `status=ok`; an empty name or zero completed stages adds `tester_name_missing` / `no_completed_stage`, sets `status=partial`, and still exports. A partial export is still worth keeping if the session is interrupted.

## 6. Export, save the JSON, and validate

1. Press `F7` (or **Export JSON**) after ticking all completed stages. The export prints a marker in the console:

   ```text
   PLAYTEST_CAPTURE profile=m0 status=ok stages=8 completed=8 issues=N report=ok export=/path/... friction=S/O/K marks=M help=H/O/S
   ```

   `issues` counts only non-empty issue rows. With `--output` omitted, the default is `user://q101_playtest_<YYYYMMDDTHHMMSSZ>.json` under `~/.local/share/godot/app_userdata/Townsmith Phase 0/`.

2. Copy the export into `docs/playtest/` (use a descriptive name such as `q101_m0_<date>.json`). Keep only the capture JSON and optional derived Markdown/notes in the repository; recordings, screenshots, raw probe logs, and save files stay local.

3. Validate and summarize:

```bash
./scripts/check_playtest_report.sh --self-test
# expected: PLAYTEST_SUMMARY_SELFTEST cases=27 status=ok

./scripts/check_playtest_report.sh docs/playtest/q101_m0_<date>.json \
  --markdown /tmp/q101_summary.md

./scripts/check_playtest_report.sh docs/playtest/q101_m0_<date>.json --json
```

With no arguments, `./scripts/check_playtest_report.sh` reads every `*.json` in `docs/playtest/`; with an empty directory it prints usage and exits 2. The summarizer accepts both default Q-101 captures (`route.id="q101"`, 30-minute route, 8 Q-101 stages) and `--profile m0` captures (`route.id="m0"`, 40-minute M0 route, 8 M0 stages). A Q-101 export keeps the original Q-101 text/Markdown headings and JSON shape; a mixed directory or M0 report labels the route set and lists M0 stages in M0 order. For an accepted report the machine-readable result is:

```text
PLAYTEST_SUMMARY reports=1 completed=1 issues=N status=ok
```

For example, a complete M0 capture with two recorded issues prints:

```text
PLAYTEST_SUMMARY reports=1 completed=1 issues=2 status=ok
```

(`status=partial` when any report has a validation warning or incomplete stages; one or more malformed files, including an unsupported `route.id`, exit 2 with `PLAYTEST_SUMMARY_ERROR ...` and no marker. Do not rewrite `route.id` to force validation.)

`--json` emits one compact deterministic JSON summary on stdout instead of the text aggregate; a valid partial report still exits 0 with `status: "partial"` and `passed: true`. Invalid reports, missing paths, and CLI errors emit a bounded JSON error object on stdout (`status: "error"`, `code`, `path`, `error`) and exit 2; strict parsing rejects `--json=VALUE`, duplicate `--json`, unknown flags, and stray positionals. The full schema, error codes, and exit codes are in [[66 - Playtest Kit]] §9 (Summarizing exports).

## 7. Stuck moments, consent, and observer behavior

- Do not coach for the first **two minutes**. Note what the tester tried first, what they expected, and exact modal/HUD text or quotes in their own words.
- When the tester is stuck, log the timestamp and stage; press `F11` to mark it `stuck` and add a one-line note. Let them work for up to two minutes. Only after two minutes may you give a minimal nudge (for example, point at the HUD/controls overlay), and then record the help (`hints_shown` or `help_opened`). If still blocked, mark the stage `stuck`, note a blocker, and continue if the route can continue; do not drive the game for them.
- Do not fix bugs or open developer docs during the session. Record exact repro keys/clicks, severity, and evidence (screenshot/recording if consented, modal text, HUD line).
- If the game crashes or stalls, note the timestamp, stage, and last action; if possible export a partial capture before restarting. A missing stage is `status=partial`, not a reason to discard the session.
- **Privacy:** never commit personal data. Use tester initials or an ID in `tester.name`; do not put full names, contact details, or secrets in fields/notes. Commit only the capture JSON (and optional derived summary/report) in `docs/playtest/`; do not commit screen recordings, screenshots, raw `playtest_session` probe JSON, `godot.log`, crash bundles, or save files. Keep recordings local, shared only with consent. The capture form records observer-entered fields and timing metadata, not keystrokes or game state.

## 8. After the session

- [ ] Restore the default saves moved aside in §3 and keep recordings local.
- [ ] Record the **top three issues** (ranked by severity/frequency) and tester quotes in the [[66 - Playtest Kit]] §8 run record or linked note; attach the capture JSON and the summary/validation output from §6.
- [ ] Review whether the findings justify a **balance tuning** change in `godot/campaign_balance.gd` ([[94 - Vertical Slice M0]] §20); tune from recorded evidence, not guesses.
- [ ] Only after a real, complete session: move **Q-101** in [[09 - Open Questions]] to **Answered** with the date, mean rating, and top issue; update M0.6/status rows in [[94 - Vertical Slice M0]], [[97 - M0 Release Note]], and [[00 - Start Here]]. If a finding changes a decision, add/update an ADR; if it changes tutorial order/wording, update [[65 - Tutorial]] in the same PR.
- [ ] Keep [[108 - M0 Gate Evidence]] dated rehearsal history intact; add new dated human-session evidence rather than rewriting the rehearsal tables. Never mark M0.6 accepted on a form smoke alone.

## 9. Related

- [[66 - Playtest Kit]] — full Q-101 kit, observer checklist, ratings, run-record template, and capture schema.
- [[94 - Vertical Slice M0]] — M0 loop, M0.6, and balance knobs.
- [[100 - Manual Test Checklist]] — broader manual pass and bug-reporting checklist.
- [[108 - M0 Gate Evidence]] — automated rehearsal evidence and the outstanding human item.
- [[09 - Open Questions]] — Q-101.
