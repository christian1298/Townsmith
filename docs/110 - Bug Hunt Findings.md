---
title: Bug Hunt Findings
project: Townsmith
status: audit-report
updated: 2026-12-25
tags:
  - townsmith
  - audit
  - bug-hunt
  - tech-debt
---

# 110 — Bug Hunt Findings (2026-12-25)

> [!info] What this note is
> A read-only bug hunt over the Wave 94–103 additions at `master` **`70645da7`** (through PR #1326). No source, test, script, or existing documentation was modified by the audit. Every finding below retains its stable ID (`TOOL-`/`UI-`), severity, exact `file:line`, problem statement, trigger/repro, observed vs expected result, suggested fix, and regression-test suggestion. **7 confirmed findings** are recorded: **2 P2, 5 P3**. No P0 or P1 was found in this slice.
>
> **Reconciled in Wave 105 (2026-12-25): all 7 findings are Fixed; 0 remain open.** Fix PRs #1346–#1350, #1352, #1354, and #1357 are merged on `origin/master`; each finding below records its status, fix PR, and regression evidence.
>
> Prior audit reports live in [[109 - Bug Hunt Findings]], [[95 - Code Audit Findings]], and [[78 - Code Audit Findings]]. Deferred/manual-only gaps already documented there are not repeated here.

## Summary

| Area | Findings | P2 | P3 | Status |
|---|---|---:|---:|---|
| Tooling / audit gates (TOOL-01..05) | 5 | 2 | 3 | 5 Fixed |
| Godot client / UI (UI-01..02) | 2 | 0 | 2 | 2 Fixed |
| **Total** | **7** | **2** | **5** | **0 open · 7 Fixed** |

## Audit method and baseline

- Baseline: clean `origin/master` at **`70645da7d879a1a8e80461f34dece635bdf0772d`** (`test(tooling): add UI smoke registry drift guard (#1326)`) in worktree `/media/Y/repos/Townsmith-w104-bug-hunt`, branch `docs/w104-bug-hunt`.
- Scope reviewed: recent Wave 94–103 additions (roughly PRs #1110–#1326), concentrating on new tooling scripts (`visual_regression`, `visual_matrix`, `check_docs`, `check.sh --filter/--json`, standalone UI smoke JSON, `check_ui_smoke_registry`), newly added F1/dashboard copy/export/sort/filter features, and related UI state/input/accessibility paths. Selected representative panels and the shared export template were read in full; the Rust crates and bridge were spot-checked only where the new JSON/read-only tooling touched them. This is not a full-repository audit.
- `GODOT` is not installed in this environment, so GDScript smokes were read and diff-reviewed but not executed. Tooling probes were executed with Python/shell in `/tmp/opencode` and cleaned up; no probe files were written into the repository.
- Deterministic probes used for the confirmed findings:
  - `python3 scripts/visual_regression.py compare ... --threshold nan --json` and the same with `inf` / `threshold_percent: NaN`.
  - `python3 scripts/frame_compare.py --baseline B --candidate C --json` with a `1e309` and a boolean `fps_avg` metric.
  - Temporary fixtures for `scripts/check_ui_smoke_registry.sh` (invalid allowlist category, CI comment mention) and `scripts/visual_matrix.sh` (pre-existing PNG, fake Godot capture).
  - Source-path proof and existing smoke coverage review for the GDScript findings.
- Repository gate sanity at the baseline: `python3 scripts/check_docs.py` → `DOCS files=111 errors=0 warnings=0 status=ok`; `bash scripts/check_ui_smoke_registry.sh` → `UI_SMOKE_REGISTRY status=ok ...`; `bash scripts/check_ui_smoke_registry.sh --self-test` → `cases=9 status=ok`; `bash scripts/visual_regression.sh --self-test` → `VISUAL_SELFTEST cases=7 status=ok`; `bash scripts/check_save_migration.sh --self-test` → `cases=7 status=ok`; `bash scripts/run_standalone_ui_smokes.sh --self-test` → `cases=17 status=ok`.

---

## Tooling / audit gates

### TOOL-01 — Visual regression accepts non-finite thresholds and fails open (P2)

**Status: Fixed (#1347)**

- **Evidence:** `validate_threshold` now requires a finite numeric percentage in `0..100` for CLI compare, manifest load/build, and manifest write; `strict_json_loads` rejects `NaN`/`Infinity` literals and overflowing floats; JSON output uses strict finite serialization (`allow_nan=False`). `python3 scripts/visual_regression.py self-test` prints `VISUAL_SELFTEST cases=35 status=ok` (up from 7), covering non-finite/out-of-range thresholds, persisted `NaN` manifests, and strict JSON parsing.
- **Where:** `scripts/visual_regression.py:338-341` (`run_compare` threshold conversion), `:278` (`if mad > threshold`), `:293-294` (`max_mad` / `threshold` payload), `:316-318` and `:365` (`json.dumps` without `allow_nan=False`), `:233-237` (`write_manifest` can persist a non-finite value).
- **Problem:** The `--threshold` argument and the manifest's `threshold_percent` are converted with `float()` but never checked with `math.isfinite`. In Python, `nan` compares false against every value, so `if mad > threshold` is false for every changed image and the harness reports the comparison as **ok**. `inf` passes by construction. The resulting JSON summary also emits bare `NaN`/`Infinity`, which are not valid strict JSON tokens.
- **Trigger/repro:** Compare a visibly changed PNG against a baseline manifest, then run `python3 scripts/visual_regression.py compare --manifest M --baseline-dir B --current-dir C --threshold nan --json` (and `--threshold inf`, or a manifest with `"threshold_percent": NaN`).
- **Observed:** Exit `0`; output `{"changed":0,...,"max_mad":54.967,...,"status":"ok","threshold":NaN}`. A grossly changed image (`MAD ≈ 54.97`) is accepted. `--threshold 0.5` and `--threshold -1` rejected the same image, so only the non-finite values bypass the check. `--threshold inf` returns `"threshold":Infinity` with the same false pass. `write_manifest` with a non-finite threshold likewise writes non-standard JSON.
- **Expected:** Non-finite thresholds (from CLI or manifest) are refused as invalid input (exit `2`/usage error) or otherwise never turn a mismatch into a pass; emitted JSON contains only finite values.
- **Suggested fix:** Validate `math.isfinite(threshold)` and a sensible non-negative range both in `run_compare` and when loading the manifest (including `build_manifest`/`write_manifest` input), and pass `allow_nan=False` to JSON serialization so invalid numbers fail closed.
- **Regression test:** Extend `visual_regression.py --self-test` with `threshold=float("nan")`, `float("inf")`, a negative manifest threshold, and a persisted manifest with `NaN`; assert an error exit/non-ok status and that JSON output parses with `json.loads(..., parse_constant=...)` rejecting `NaN`/`Infinity`.

### TOOL-02 — Frame comparator accepts non-finite and boolean metrics, emits invalid JSON and fails open (P2)

**Status: Fixed (#1346)**

- **Evidence:** `metric()` rejects booleans, strings, nulls, arrays/objects, non-positive values, and non-finite values (`invalid_metric`); overflowed percent deltas return `non_finite_delta`; reports and `--json` output are strict finite JSON. `python3 scripts/frame_compare.py --self-test` prints `FRAME_COMPARE_SELFTEST status=ok cases=71`, covering `1e309`/`Infinity`/`-Infinity`/`NaN`/booleans/strings/arrays/objects/null/zero/negative/missing on both `fps_avg` and `frametime_ms_p95` for baseline and candidate plus strict JSON pass/regression reports.
- **Where:** `scripts/frame_compare.py:64-71` (`metric`), `:169-170` (FPS/p95 failure comparisons), `:160-165` (metrics payload), `:194-207` (`emit` JSON with default `allow_nan=True`).
- **Problem:** `metric()` rejects NaN (`value != value`) but accepts `+inf` and `-inf` because it never calls `math.isfinite`. A JSON report containing `1e309` (parsed by Python `json` to `inf`) therefore produces an infinite delta; `fps_delta < -tolerance` is false, so the FPS regression check passes. It also accepts JSON booleans (`bool` is a subclass of `int`) as numeric metrics. With `--json`, the payload then contains bare `Infinity`, which is not strict JSON.
- **Trigger/repro:** Baseline `fps_avg: 60.0`, `frametime_ms_p95: 16.0`; candidate `fps_avg: 1e309` (or literal `Infinity`), same p95. Run `python3 scripts/frame_compare.py --baseline B --candidate C --json`. A second candidate with `fps_avg: true` was also accepted as `1.0` (exit `1`, regression) instead of being rejected as an invalid report (`exit 2`).
- **Observed:** For the `1e309` candidate: exit `0`, `"status":"ok"`, `"reason":"ok"`, FPS check `"status":"pass","value":Infinity`, and metrics containing `"candidate_fps":Infinity`, `"fps_delta_pct":Infinity`. For `true`: exit `1` with `candidate_fps: 1.0` and `fps_delta_pct: -98.3` (wrong metric, not `invalid_metric`). The emitted JSON is rejected by strict parsers because of the bare `Infinity` token.
- **Expected:** Non-finite values and booleans are rejected with `FRAME_COMPARE status=error` / exit `2`; only finite numeric metrics reach comparison and JSON output.
- **Suggested fix:** In `metric()`, reject `isinstance(value, bool)` and require `math.isfinite(float(value))` in addition to `> 0`; use `allow_nan=False` for JSON emission. Mirror the finite/threshold validation already used by `compare_bench.py`.
- **Regression test:** Add comparator cases for `fps_avg`/`frametime_ms_p95` set to `1e309`, `inf`, `-inf`, `NaN`, `true`, and strings; assert exit `2` and parseable strict JSON for `--json`.

### TOOL-03 — UI smoke registry drift guard does not validate allowlist categories (P3)

**Status: Fixed (#1350)**

- **Evidence:** The guard's allowlist parser validates categories against `^(tooling|bench|server|editor|manual-ui)$` and rejects any other value as `malformed allowlist row` (`malformed=1`, exit 1). The new self-test case is `invalid_allowlist_category`. #1350 reported `UI_SMOKE_REGISTRY_SELFTEST cases=11 status=ok`; #1354 later added six JSON-mode cases for the current `cases=17 status=ok`.
- **Where:** `scripts/check_ui_smoke_registry.sh:321-343` (allowlist parser), documentation at `scripts/ui_smoke_registry_allowlist.txt:10-13` (`Categories: tooling, bench, server, editor, manual-ui`).
- **Problem:** The allowlist parser checks that the name/category/reason fields are non-empty and that the name matches `smoke_[a-z0-9_]+`, but it accepts any non-empty category string. The documented category enum is not enforced, so category drift or a typo silently passes the guard.
- **Trigger/repro:** In a temporary copy of the guard fixture (the same layout as `--self-test`, with four tracked smoke scripts and one allowlisted script), set the allowlist row to `smoke_delta<TAB>bogus_category<TAB>fixture reason` and run `bash scripts/check_ui_smoke_registry.sh`.
- **Observed:** Exit `0`; `UI_SMOKE_REGISTRY status=ok scripts=4 registered=1 m0=1 ci=1 allowlisted=1 missing=0 duplicate=0 unregistered=0 stale=0 malformed=0`.
- **Expected:** A row with a category outside `tooling|bench|server|editor|manual-ui` is reported as a malformed allowlist row (`malformed=1`, exit `1`).
- **Suggested fix:** Validate `category` against the fixed enum (for example `[[ "$category" =~ ^(tooling|bench|server|editor|manual-ui)$ ]]`) before inserting into `allow`; keep `--self-test` fixtures on documented categories.
- **Regression test:** Add a self-test case with an invalid category and assert exit `1`, `malformed=1`, and the `malformed allowlist row` diagnostic.

### TOOL-04 — CI category in the UI smoke registry guard treats comments as executed smokes (P3)

**Status: Fixed (#1350)**

- **Evidence:** The CI-smoke scan now parses executable shell command lines (strips comments, ignores non-`run` YAML keys, step names, block scalars, and echoed/grepped strings, and expands multiline `for smoke ...; do bash "./scripts/$smoke.sh"; done` loops) instead of grepping free text. The new self-test case is `ci_comment_only_mention` (comment/step-name/echo mentions are not coverage and the tracked unexecuted smoke reports `unregistered=1`, exit 1). #1350 reported `cases=11`; #1354 extended the same self-test to `cases=17` with JSON-mode cases.
- **Where:** `scripts/check_ui_smoke_registry.sh:315-319` (`grep -oE 'smoke_[A-Za-z0-9_]+' "$CI_FILE" | ... sort -u`).
- **Problem:** The "referenced by CI" category is populated by a raw text grep over the whole workflow file. Any mention of a smoke basename in a YAML comment, job name, or documentation string counts as CI coverage. A tracked smoke script that no CI job executes can then pass the drift guard as `ci=1` instead of being reported as unregistered.
- **Trigger/repro:** In the temporary fixture, keep `bash ./scripts/smoke_gamma.sh` in `.github/workflows/ci.yml`, add a comment `# future: scripts/smoke_ghost.sh`, add a tracked executable `scripts/smoke_ghost.sh`, and commit both to the fixture git index. Run the guard.
- **Observed:** Exit `0`; summary includes `ci=2 ... unregistered=0 ... status=ok`. `smoke_ghost` was never invoked by the workflow.
- **Expected:** Only actual smoke invocations in CI count; the unexecuted tracked smoke is reported as unregistered (or must be registered/allowlisted), exit `1`.
- **Suggested fix:** Strip YAML comments before matching, and ideally match executable command lines (e.g., `grep -v '^[[:space:]]*#'` or parse workflow `run:` content) for `scripts/smoke_*.sh` tokens instead of free text; consider requiring the basename to be in a `bash`/`scripts/` invocation.
- **Regression test:** Add a self-test fixture where a tracked smoke is only mentioned in a CI comment; assert `unregistered=1` and exit `1`, alongside the existing real CI fixture.

### TOOL-05 — `visual_matrix.sh` counts stale PNGs from previous runs in `images=` (P3)

**Status: Fixed (#1349)**

- **Evidence:** Captures now render into an isolated staging directory; only the expected theme × scale × view PNGs are published, stale matrix PNGs in managed `<out>/<theme>/<scale>/` directories are removed, missing/unexpected outputs fail the run, `images=` counts the current run's outputs, and unrelated files under `<out>` are preserved. `bash scripts/visual_matrix.sh --self-test` prints `VISUAL_MATRIX_SELFTEST cases=11 status=ok` (5 cases in #1349, including pre-seeded stale PNG cleanup and partial reruns; #1352 added the strict-JSON cases).
- **Where:** `scripts/visual_matrix.sh:95-100` (`WORK_DIR` cleanup and `mkdir -p "$OUT_DIR"`), `:141-144` (`find "$OUT_DIR" -name '*.png' | wc -l` and final status line).
- **Problem:** The work directory is removed before capture, but the output directory is never cleared or provenance-checked. The final `images=` count is a recursive `find` over all PNGs under `OUT_DIR`, so images left from an earlier matrix run (different themes/scales/views or a previous failed run) remain on disk and inflate the image count relative to `combos=`.
- **Trigger/repro:** With a fake `GODOT` that writes one PNG plus the `VISUAL_CAPTURE`/`VISUAL_CAPTURE_COMBO` markers for a single requested cell, pre-seed `OUT_DIR/dark/100/stale.png`, then run `VISUAL_MATRIX_WORK_DIR=... GODOT=/tmp/fake DISPLAY=:0 bash scripts/visual_matrix.sh --themes dark --scales 100 --views hud --out OUT_DIR`.
- **Observed:** Exit `0`; `VISUAL_MATRIX status=ok combos=1 images=2 out=...`; both `dark/100/hud.png` and the stale `dark/100/stale.png` remain. For a real full matrix followed by a single-view rerun, the count similarly reports all old PNGs.
- **Expected:** The reported `images=` count reflects the files produced by this capture (or the output is explicitly cleaned/validated so stale PNGs are not attributed to the run).
- **Suggested fix:** Define the expected output set from the requested themes x scales x views (and error/remove unexpected files), or clean `OUT_DIR` before capture, or count the PNG paths produced by `visual_capture.gd` (capture log) rather than `find OUT_DIR -name '*.png'`.
- **Regression test:** Add a Godot-free fake-capture self-test with a pre-existing PNG in `OUT_DIR` and assert either `images=1` or the stale file is removed/refused; also cover a partial rerun.

---

## Godot client / UI

### UI-01 — Editor help filter consumes Home/End (and scroll keys) while the filter field owns focus (P3)

**Status: Fixed (#1339 guard, #1348 regression, #1357 F12)**

- **Evidence:** #1339 added `if filter_has_focus(): return false` guards for Up/Down/PageUp/PageDown/Home/End in `handle_key()` so `_input()` leaves those keys to the focused LineEdit; #1348 added filter-focused Home/End/Up/Down/caret regression checks (`filterkeys.*`) in `editor_help_filter_smoke.gd`; #1357 added the same focus guard to `KEY_F12` and extended the text-input isolation audit to 56 fields (`INPUT_ISOLATION checks=2547 fields=56`, including editor-help filter). The audit baseline `70645da7` predates #1339, which landed before the Wave 105 fix wave.
- **Where:** `godot/editor_help.gd:813-834` (`handle_key` matches `KEY_UP`, `KEY_DOWN`, `KEY_PAGEUP`, `KEY_PAGEDOWN`, `KEY_HOME`, `KEY_END` unconditionally), `:854-865` (`if not filter_has_focus()` guard applied only to Left/Right/Enter), `:892-899` (`_input` marks handled when `handle_key` returns true).
- **Problem:** The editor help live filter (`#1120`) documents that while the filter LineEdit owns focus, printable keys and text-editing shortcuts stay with the LineEdit. However `handle_key()` matches `KEY_HOME`/`KEY_END` (and `KEY_UP`/`KEY_DOWN`/`KEY_PAGEUP`/`KEY_PAGEDOWN`) before checking `filter_has_focus()`. When focus is on the filter field, pressing Home or End scrolls the help list to the start/end and returns `true`; `_input()` then calls `set_input_as_handled()`, so the LineEdit never receives the caret move. The filter-focused smoke path does not catch it because `editor_help_filter_smoke.gd` only exercises `handle_key(KEY_HOME/KEY_END)` with `_root.grab_focus()` (lines 331/335), not while the filter field is focused.
- **Trigger/repro:** Open the in-editor controls help (`?`, `F12`, or `Ctrl+F`), type a query into the focused filter field, place the caret in the middle, then press `Home` or `End`.
- **Observed:** The overlay's scroll offset jumps to the top/bottom and the caret does not move within the LineEdit (event consumed by `_input`). `PageUp`/`PageDown` similarly scroll the list instead of being left to the field.
- **Expected:** Home/End (and other text-navigation keys) go to the focused LineEdit so the caret moves; the help list only scrolls when the field is not focused.
- **Suggested fix:** Move the `KEY_UP`/`KEY_DOWN`/`KEY_PAGEUP`/`KEY_PAGEDOWN`/`KEY_HOME`/`KEY_END` branches below the `if filter_has_focus(): return false` guard (keeping Tab, Escape two-step, F12, slash/question and Ctrl+F handling as-is). Consider the same guard review for the similar pause-menu `controls_overlay.gd` handler, which predates this wave.
- **Regression test:** In `godot/editor_help_filter_smoke.gd`, focus the filter field and send real `InputEventKey` Home/End/Up/Down (or assert `handle_key(KEY_HOME) == false` while `filter_has_focus()`), then verify `scroll_offset()` is unchanged and a focused LineEdit caret position is preserved.

### UI-02 — Copy seam refusal still reports `clipboard: true` in three new export templates (P3)

**Status: Fixed (#1348)**

- **Evidence:** #1348 moves `result["clipboard"] = true` into the seam-accepted branch of `ColorMode.copy_modes`, `OverlayPalette.copy_palette`, and `BugBundle.copy_bundle`; a refused seam returns `clipboard: false` while preserving `written: false`, `status: "unavailable"`, `reason: "refused"`, and `text`. The three export smokes now assert `not bool(refused["clipboard"])` (`copy.refused_clipboard`) and no model/palette/save mutation (`copy.refused_no_mutation`); accepted-seam and headless assertions are unchanged.
- **Where:** `godot/color_mode.gd:530-535` (`copy_modes`), `godot/overlay_palette.gd:1587-1592` (`copy_palette`), `godot/bug_bundle.gd:637-642` (`copy_bundle`).
- **Problem:** All three copy functions set `result["clipboard"] = true` **before** invoking the injectable `clipboard_seam(text)`. When the seam returns `false` (refusal), they correctly set `written = false`, `status = "unavailable"`, and `reason = "refused"`, but leave `clipboard = true`. That contradicts the "honest unavailable clipboard" contract documented in each module and differs from the sibling export paths (`language_packs.gd`, `advisor_history.gd`, `camera_presets.gd`, `minimap_legend.gd`, `resource_packs.gd`, `toast_center.gd`), which only set `clipboard = true` on acceptance. The existing smokes check `written`, `status`, `reason`, and `text` on a refused seam but do not assert `clipboard` (`color_mode_export_smoke.gd:403-410`, `overlay_palette_export_smoke.gd:318-325`, `bug_bundle_export_smoke.gd:393-400`).
- **Trigger/repro:** Call `ColorMode.copy_modes(en, "off", func(_text): return false)` (same for `OverlayPalette.copy_palette(...)` and `BugBundle.copy_bundle(...)`); inspect the returned dictionary.
- **Observed:** `{ok: true, status: "unavailable", written: false, reason: "refused", clipboard: true, text: ...}`. No clipboard write occurred.
- **Expected:** `clipboard: false` when the seam refuses (matching the other copy actions and the honest-failure contract); `clipboard: true` only when the clipboard actually accepted the text.
- **Suggested fix:** Move `result["clipboard"] = true` into the accepted branch after the seam call (or set it to the boolean acceptance value), keeping `written`/`status`/`reason` as they are.
- **Regression test:** In each export smoke's refused-seam case, assert `not bool(refused["clipboard"])` (and keep the accepted-seam and headless assertions); verify no palette/store/save mutation.

---

## Wave 105 reconciliation (2026-12-25)

| Finding | Status | Fix PR(s) | Regression evidence |
|---|---|---|---|
| TOOL-01 | Fixed | #1347 | `scripts/visual_regression.py`: finite 0..100 threshold validation + strict JSON; `VISUAL_SELFTEST cases=35 status=ok` |
| TOOL-02 | Fixed | #1346 | `scripts/frame_compare.py`: non-finite/boolean metric rejection + strict JSON; `FRAME_COMPARE_SELFTEST status=ok cases=71` |
| TOOL-03 | Fixed | #1350 (extended #1354) | `scripts/check_ui_smoke_registry.sh`: allowlist category enum; `invalid_allowlist_category` self-test; `cases=11` in #1350, `cases=17` now |
| TOOL-04 | Fixed | #1350 (extended #1354) | Executable CI invocation scan; `ci_comment_only_mention` self-test; `cases=11` in #1350, `cases=17` now |
| TOOL-05 | Fixed | #1349 (extended #1352) | `scripts/visual_matrix.sh`: staging/cleanup/run-scoped `images=`; `VISUAL_MATRIX_SELFTEST cases=11 status=ok` (5 in #1349) |
| UI-01 | Fixed | #1339 guard; #1348 regression; #1357 F12/audit | `editor_help_filter_smoke.gd` `filterkeys.*`; `INPUT_ISOLATION checks=2547 fields=56` |
| UI-02 | Fixed | #1348 | `copy.refused_clipboard` + `copy.refused_no_mutation` in color-mode, overlay-palette, and bug-bundle export smokes |

Verification run for this docs reconciliation (2026-12-25, merged tree `a2a7b410`):

```text
VISUAL_SELFTEST cases=35 status=ok
FRAME_COMPARE_SELFTEST status=ok cases=71
VISUAL_MATRIX_SELFTEST cases=11 status=ok
UI_SMOKE_REGISTRY_SELFTEST cases=17 status=ok
```

The GDScript regression assertions above are reviewed in the merged commit diffs and remain headless Godot smokes; this docs-only reconciliation did not re-run UI smokes.

## Coverage notes

- No Rust/bridge or content/save-identity defect was confirmed in this pass; those areas were reviewed only around the tooling/JSON boundaries and were not exhaustively re-audited. No source or test fixes were made here.
- The confirmed findings are all read-only, deterministic, and reproducible from the baseline commit; none changes an accepted ADR. Suggested follow-up work is limited to the small fixes and self-test extensions listed per finding.
