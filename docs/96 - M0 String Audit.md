---
title: M0 String Audit
project: Townsmith
status: active
updated: 2026-12-06
tags: [m0, localization, audit]
---

# 96 — M0 String Audit

> [!summary]
> Static audit of the M0 player surface for hardcoded English and EN/DE parity. **No blockers found.** The player-visible M0 flow is fully key-based; the remaining literals are smoke fixtures, fallback arguments, or format assemblies.

## 1. Scope

Player-visible M0 surface only:

- `godot/main_menu.gd` (New City, Resume, Settings, hints)
- `godot/world_placement.gd` (HUD, modals, campaign toasts, free-play hint, prompts)
- `godot/campaign_panel.gd` (objective panel, founding state)
- `godot/pause_menu.gd` (pause overlay, audio settings)
- `godot/world_i18n.gd` (EN/DE tables)

Developer-only scenes, benchmark harnesses, console markers, and debug prints are out of scope.

## 2. Method

- Regex scan for direct assignments in the four UI scripts: `.text = "…"`, `_set_modal("…")`, `_show_campaign_toast("…")`.
- Programmatic comparison of the `en` and `de` tables in `world_i18n.gd`: total keys, missing keys per locale, and identical values containing four or more letters (an untranslated-value heuristic).
- Manual classification of every literal hit by surrounding code.

The comparison is deterministic and was run twice; both runs produced identical counts.

## 3. Hardcoded literals

**12 hits in the M0 scripts. Classification: 0 blocker, 0 minor, 12 acceptable.**

| File | Count | What it is |
|---|---|---|
| `world_placement.gd` | 9 | 7 smoke fixtures (`toast-probe`, `Riverside`, `Stale Riverside`, `Settlement status check/error`, empty string), 2 fallback label arguments (`"Settlement"`, `"player"`) used only when a bridge record lacks those fields |
| `campaign_panel.gd` | 1 | `"First Settlement"` constructor fallback; the localized title replaces it in `configure()`/`refresh()` |
| `pause_menu.gd` | 1 | `"%d%%"` volume percentage format |
| `main_menu.gd` | 0 | fully key-based |

The two `%s` multi-line HUD assemblies are format strings over localized fragments, not untranslated sentences.

## 4. EN/DE parity

| Metric | Value |
|---|---|
| Total keys | **725 per locale** |
| Missing in DE | **0** |
| Missing in EN | **0** |
| `base.ui.campaign.*` | 21 / 21 |
| `base.ui.pause.*` | 24 / 24 |
| `base.ui.menu.*` | 39 / 39 |
| Identical EN/DE values | 32 |

The 32 identical values are format-only or punctuation strings (`{completed}/{total}`, `OK`, `—`), proper nouns, or shared tokens such as `base.ui.hud.tutorial_line`. No player sentence is untranslated.

## 5. Follow-ups

1. Add a committed `scripts/check_locale.sh` (or a Rust/Godot test) that fails CI when the EN/DE key sets differ; parity is currently proven by this audit, not by a gate.
2. Extend the identical-value heuristic to a curated allowlist so future untranslated sentences fail, not just report.
3. When the mod-manager surface becomes player-facing, re-run this audit for its strings (currently developer-only and English).
4. Keep smoke-fixture literals out of the player path; if a fixture string ever reaches a modal, route it through a test-only key.

## 6. Verdict

M0 is **localization-clean** for player-visible text. The gap is the missing automated parity gate, not missing translations.

## 7. 2026-12-05 refresh (guided-flow wave)

Recomputed after the hint, controls-help, toast, and save-slot keys landed. The §4 counts are **superseded** and kept for history.

| Metric | Before | After |
|---|---|---|
| EN keys | 725 | **786** |
| DE keys | 725 | **786** |
| Missing in either direction | 0 | **0** |
| `base.ui.campaign.*` | 21 | **27** |
| `base.ui.menu.*` | 39 | **39** |
| `base.ui.pause.*` | 24 | **24** |
| `base.ui.controls.*` | n/a | **30** |
| Identical EN/DE values | 32 | **36** |

The 36 identical values remain format-only (`{completed}/{total}`, `{code}: {message}`, `{name} #{id}`), shared tokens/cognates (`Audio`, `Simulation`, `System`, `Tutorial`, `Status`, `Name`), or proper nouns (`Townsmith`, `Fixture`). No player sentence is untranslated.

The automated parity gate now exists: `scripts/check_locale.sh` prints `LOCALE_CHECK editor=111 world=773 content=34 status=ok` and `PSEUDO_LOCALE editor=111 world=773 content=34 long=13 status=ok`. The counts moved 761 → 768 (slot picker) → 773 (autosave status keys) → 786 (slot rename/delete + editor shapes). Parity stayed at 0 missing. Editor keys are 177 in a separate table. Follow-up #1 from §5 is therefore closed; the audit is no longer the only parity evidence.

Hardcoded-literal re-scan of the M0 surface found no new player-facing sentences. The new panel hint, toast, controls-help, and slot strings are all key-based; the remaining literals are separators (`•`, `✓`), printf fragments (`%s\n%s`, `%d%%`), smoke fixtures, and fallback arguments.

### Refresh follow-ups (replaces §5 ordering)

1. Keep the pseudo-locale long-string count under its current bound when the next UI slice lands.
2. Re-run this audit when the save-slot picker merges (new menu strings).
3. Add the mod-manager surface when it becomes player-facing.
4. If a new fallback literal ever appears in a player path, route it through a test-only key rather than adding it to the allowed list.


## 8. 2026-12-06 editor-wave refresh

Re-run after the editor authoring wave (#729 metadata, #730 help, #731 selection, #733 slot rename/delete, #734 line/box/mirror).

### Counts (authoritative, from `scripts/check_locale.sh`)

| Table | EN | DE | Missing |
|---|---:|---:|---:|
| `world_i18n.gd` | 786 | 786 | 0 |
| `editor_i18n.gd` | 177 | 177 | 0 |
| `content_i18n.gd` | 34 | 34 | 0 |

`LOCALE_CHECK editor=177 world=786 content=34 status=ok`; `PSEUDO_LOCALE editor=177 world=786 content=34 long=13 status=ok`.

The §4 counts (725/locale), the §7 gate line (`editor=111 world=773`), and the older "editor keys are 115" figure are **superseded** by this table. The §7 narrative already reported 786; only its gate line lagged.

### Literal scan

Fifteen `.text =` assignments in the M0/editor surface are format joins, empty resets, or smoke fixtures: `editor.gd` palette/help joins (2), `main_menu.gd` empty settings status (1), `world_placement.gd` HUD/citizen joins and `Riverside` fixtures (12). **0 blockers, 0 new player-facing sentences.**

### Findings

1. **Minor:** `world_i18n.gd` DE `base.ui.settlement_editor.help` keeps `claim`, `name`, and `move` in English inside an otherwise German line. Developer scene, not the player path; fix in an i18n slice.
2. **Minor:** `scripts/check_locale.sh` header examples still show `keys=111 / 265`; they are floors, not counts, but the comment is stale.

### Refresh follow-ups

1. Translate the DE settlement-editor help tokens.
2. Update the `check_locale.sh` header examples to the current floor/keys.
3. Re-run this audit when the metadata form, palette chips, or library UI add player-visible editor strings.
4. Keep the pseudo-locale long-string bound in the same PR as any new long sentence.
5. Add the editor's new tool names (grid, palette, metadata, thumbnail, library) to the literal scan when they land.

### Wave 62 supersession (2026-12-06)

The totals above describe `76e39b9`. After the grid/ruler and Continue-summary slices the authoritative counts are `LOCALE_CHECK editor=181 world=791 content=34 status=ok` (0 missing). The §8 figures remain valid for their commit; use the gate line here for current work.

### Save cap and hitch codes (2026-12-06)

`save.too_large` and the `AUTOSAVE_HITCH` marker are developer-facing error codes and smoke output, not localized UI. No new EN/DE keys are expected for the 256 MiB server write cap, the bridge's 64 MiB cap, or the autosave cost probe; the key counts in this audit are unchanged.

## 9. Wave 64 totals (2026-12-06)

`LOCALE_CHECK editor=181 world=794 content=34 status=ok`; `PSEUDO_LOCALE ... long=13 status=ok`; 0 missing. The three new world keys are the pause save-to-slot label, `Saved slot N`, and its a11y name. Earlier 786-world totals are superseded.

## 10. Wave 66 totals (2026-12-07)

`LOCALE_CHECK editor=235 world=794 content=34 status=ok`; `PSEUDO_LOCALE editor=235 world=794 content=34 long=13 status=ok`; 0 missing. The editor gained 54 keys over the Wave 64 total: metadata labels and validation, nine palette descriptions, history panel rows, first-run card, save-to-library, browser chrome, thumbnails, and the live stats lines. `LOCALE_SMOKE keys=235` matches the static editor count. §9 remains the Wave 64 record.

## 11. Wave 67 totals (2026-12-08)

`LOCALE_CHECK editor=267 world=803 content=34 status=ok`; `PSEUDO_LOCALE editor=267 world=803 content=34 long=13 status=ok`; 0 missing. The editor gained 32 keys over Wave 66: library import/popup, New blueprint, door hinge/axis labels and statuses, stats warnings, the playtest wrapper/help row, and the metrics last-save summary. `LOCALE_SMOKE keys=267` matches the static editor count. §10 remains the Wave 66 record.

## 12. Wave 68 totals (2026-12-08)

`LOCALE_CHECK editor=272 world=803 content=34 status=ok`; `PSEUDO_LOCALE editor=272 world=803 content=34 long=13 status=ok`; 0 missing. The editor gained five Back-to-menu keys; the world gained seven slot-copy keys. No new browser filter/keyboard strings beyond the editor table total already counted.

## 13. Wave 69 totals (2026-12-09)

`LOCALE_CHECK editor=274 world=837 content=34 status=ok`; `PSEUDO_LOCALE editor=274 world=837 content=34 long=13 status=ok`; 0 missing. The editor gained the library repair and thumbnail strings; the world gained window mode, VSync/FPS, UI scale, pause restart, and tutorial skip keys. `LOCALE_SMOKE keys=274` matches the editor count. §10–§12 remain the earlier records.

## 14. Wave 70 totals (2026-12-09)

`LOCALE_CHECK editor=283 world=845 content=34 status=ok`; `PSEUDO_LOCALE editor=283 world=845 content=34 long=13 status=ok`; 0 missing. The editor gained library delete strings; the world gained camera sensitivity/invert and the settings reset action. `LOCALE_SMOKE keys=274` is the editor-runtime subset. §10–§13 remain the earlier records.
