---
title: Settings and Accessibility
project: Townsmith
status: active
updated: 2026-12-26
tags:
  - townsmith
  - settings
  - accessibility
  - ui
---

# 102 — Settings and Accessibility

> [!summary]
> Where player settings live, what each one does, and the accessibility contracts that currently ship. Every persisted value is validated on load and has a safe default for old or future files. This is the player-facing companion to [[101 - Phase 8 Release Readiness]].

## 1. Settings file

Settings live in Godot's user data directory. The `default` profile keeps the
legacy file:

```text
user://settings.cfg
```

On this Linux workstation:

```text
~/.local/share/godot/app_userdata/Townsmith Phase 0/settings.cfg
```

A named profile scopes the same persistence files under one directory:

```text
user://profiles/<id>/settings.cfg
user://profiles/<id>/input_bindings.cfg
user://profiles/<id>/editor_prefs.cfg
user://profiles/<id>/editor_recent_materials.cfg
user://profiles/<id>/onboarding.cfg
user://profiles/<id>/first_hour.cfg
user://profiles/<id>/policy_presets.cfg
user://profiles/<id>/notifications.cfg
user://profiles/<id>/advisor_history.cfg
```

The first-hour guide dismissal follows the same rule: `default` writes
`user://first_hour.cfg`, while a named profile writes
`user://profiles/<id>/first_hour.cfg`.
The mod manager's single-live-pack selection uses the same per-profile settings
file: `[live_pack]` (`version=1`, `pack_id`, `pack_dir`) lives beside the
MenuSettings keys in `user://settings.cfg` or
`user://profiles/<id>/settings.cfg`. Writes are atomic (`.tmp` sibling plus
rename), preserve every unrelated section/key, and store None (base) as an
empty `pack_id`/`pack_dir`. `MenuSettings.save_to` preserves the unrelated
section across Settings saves, and the 30-key settings export/import document
still excludes it. Apply is the only writer; Cancel restores the staged row,
and a hand-edited missing/invalid pack fails closed at world startup without
touching the file or any save (`docs/91` §10, `docs/93`).


Editor recently-used materials follow the same profile layout: `default` keeps `user://editor_recent_materials.cfg`, while a named profile uses `user://profiles/<id>/editor_recent_materials.cfg`. The folder is created lazily by the first valid material selection, never by a load. Each file is a bounded (4 KiB) versioned `[recent_materials]` `ConfigFile` (`version = 1` and ordered integer `ids`, feature cap 8, atomic `.tmp` rename); missing, corrupt, unreadable, oversized, wrong-version/legacy, wrong-type, duplicate, or unknown/removed ids sanitize or fall back to an empty row. An empty list removes the file cleanly, clearing removes only the active profile's file, and a new profile starts empty with no file. Only the active profile is written; `.tsbp` saves, checksums, and `MenuSettings.save_to` are untouched. Headless contract: `EDITOR_RECENT_PERSIST status=ok checks=43 persist=1 reload=1 isolate=1 cap=1 corrupt=1 clear=1 pad=1 i18n=1` and `EDITOR_RECENT_PERSIST_SMOKE OK` (`scripts/smoke_editor_recent_persist.sh`, isolated temp `XDG_DATA_HOME`, `--profile editor_recent_persist_smoke`, seed+verify processes).

Saved policy presets from the standalone policy editor follow the same profile layout: `default` writes `user://policy_presets.cfg`, while a named profile writes `user://profiles/<id>/policy_presets.cfg`. The folder is created lazily by the first preset save, never by a load, and a missing/corrupt/future-version file falls back to an empty saved-preset list. Each file is a versioned `[presets]` config holding at most 16 entries with sanitized 1–32-character names and values clamped to the bridge bounds; it is independent of world saves and the bridge registry, and only the editor's existing Create/Save changes/Confirm rates actions can write a policy. Deleting a saved preset asks for confirmation with **Cancel** focused by default and removes only that profile entry. Headless contract: `POLICY_PRESETS_SAVE status=ok checks=138 save=1 apply=1 delete=1 cancel=1 cap=1 invalid=1 persist=1 pad=1 pending=1 readonly=1 i18n=1` and `POLICY_PRESETS_SAVE_SMOKE OK` (`scripts/smoke_policy_presets_save.sh`, isolated temp `XDG_DATA_HOME`, `--profile policy_presets_save_smoke`).

The standalone policy editor's focusable **Copy** / **Export TSV** actions export all modeled district policies as deterministic EN/DE TSV from `user://exports/policy_editor.tsv` (or a test-provided path): atomic `.tmp` + rename, 1,024-row / 1 MiB caps, `—` + localized Missing reasons for absent/wrong-type/non-finite fields, TSV escaping, headless clipboard reporting, focus/Ctrl+C/pad routing, and bounded status/live/a11y text (<=120-character names, <=240-character descriptions, pseudo-locale guard green). Export is the only write; bridge registry checksums and saves stay unchanged. Headless contract: `POLICY_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` and `POLICY_EXPORT_SMOKE OK` (`scripts/smoke_policy_export.sh`).

Notification acknowledgements use the same profile layout: `default` writes
`user://notifications.cfg`, while a named profile writes
`user://profiles/<id>/notifications.cfg`. The file is a dedicated atomic v1
`[ack]` ConfigFile (`version=1`, `keys=[...]`) holding at most 128 validated
stable ack keys of up to 96 characters, with saves written through
`<path>.tmp` and atomic rename and the profile directory created lazily by the
first save. A missing, unreadable, corrupt, oversized (>32 KiB), wrong-version,
or wrong-typed file falls back to an empty acknowledged set without touching
settings, world saves, or checksums. `Clear all` empties the history and removes
the file; New City and Restart City remove it to re-arm unread state; city load
keeps the profile's acknowledged keys while the in-memory history starts empty.

Advisor acknowledgements, per-warning mutes, and bounded recent acknowledgement/dismissal history use the same profile rule: `default` writes `user://advisor_history.cfg`, a named profile writes `user://profiles/<id>/advisor_history.cfg` (`Profile.advisor_history_path()`, docs/57 §5.14). The file is atomic (`<path>.tmp` rename), lazily creates its profile directory on the first explicit Acknowledge/Mute/clear, stores only stable sanitized warning keys (`code|severity|target`) in additive `[advisor] version=1` (`ack_count`/`ack_N`, optional `mute_count`/`mute_N`, `history_count`/`history_action_N`/`history_key_N`; old v1 files without mutes load cleanly), and caps acknowledgements and history at 32 each and mutes at 64 (deterministic sorted mutes, newest-first deterministic history). Missing, corrupt, wrong-version, or >64 KiB files fall back to empty without writing; unknown/malformed keys and non-numeric mute counts are pruned/sanitized, active acknowledgements re-arm when warnings leave the report, and mutes persist across report refreshes/absence. `M`/pad delete-MISC5 or the per-row Mute control persists a mute; the Muted warnings block lists bounded rows with per-row **Unmute** and an **Unmute all** control (preserves acknowledgements/history), **Clear history** removes the file including mutes, and New City clears mutes too for that profile. Session `X`/pad `Y` dismissal remains in-memory only (its history event is recorded). No game save, settings key, checksum, economy, or simulation state is touched. Headless contracts: `ADVISOR_HISTORY status=ok checks=<n> persist=1 reload=1 isolate=1 history=1 rearm=1 clear=1 pad=1 i18n=1` and `ADVISOR_MUTE status=ok checks=<n> mute=1 persist=1 reload=1 isolate=1 history=1 clear=1 pad=1 i18n=1` (`scripts/smoke_advisor_actions.sh`, isolated temp `XDG_DATA_HOME`). The section's focusable **Copy** / **Export TSV** actions export the full modeled messages, history, and muted keys as deterministic localized TSV to `user://exports/advisor.tsv` (atomic `.tmp` + rename, 1,024-row / 1 MiB caps) with honest headless clipboard reporting, bounded status/live/a11y strings, photo-mode hiding/refusal, and unchanged game stores/saves/checksums; contract `ADVISOR_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_advisor_export.sh`).

The **Acknowledged history** block has its own focusable **Copy** / **Export TSV** pair after **Clear history**, backed by the `advisor_history.gd` export model. The pair joins the history ring (visible rows → Clear → Sort → Copy → Export), switches with Left/Right, activates on Enter/Space/A, click, or pad A, and Ctrl+C copies history while the block owns focus. It exports every modeled history entry (up to 32) in the active display order, independent of the four-row visible slice, scroll, and focus, with localized headers for index, key, code, severity, title, detail, simulated day/time, action, acknowledged/muted/dismissed state, and Missing. Day/time are additive v1 `history_day_N` / `history_time_N` fields captured from the dashboard's simulated clock (`clock_at`: day 1 starts at 0, 60 simulated seconds per day); older entries/files without them render `—` with the localized Missing reason. Absent or malformed fields render `—` plus a reason, and TSV quoting covers tabs, newlines, carriage returns, quotes, and backslashes. Export writes atomically through a `.tmp` sibling plus rename to `user://exports/advisor_history.tsv` (injectable directory and 1,024-row / 1 MiB bounds), overwrites deterministically, accepts directory targets, and refuses empty/closed/unavailable/oversized/IO-failure states with honest codes without touching the final file. Copy uses the clipboard seam (headless records the exact text and reports unavailable), status is ≤160 characters, polite live announcements ≤80, a11y names/descriptions ≤120 after pseudo expansion, no Tween is added (Reduced motion is instant), and copy/export never mutate history entries, profile file, save, or checksum. Contract: `ADVISOR_HISTORY_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_advisor_history_export.sh`, two identical isolated runs; EN/DE keys under `base.ui.advisor.history.*`). The same block carries a focusable **Sort** row between **Clear history** and **Copy** that cycles Default → Newest first → Oldest first → Severity → Advisor → Name with pad Left/Right, Enter/Space/A, or click. Default keeps the stored newest-first order and byte-identical Copy/Export; the other modes reorder the same full modeled set (never a filtered subset) by simulated day/time, attention-first severity, advisor code, or localized title, always ending on recency and then the stored sequence so equal keys never depend on payload or dictionary order. The four-row visible slice and Copy/Export share the active order, the sort is session-only (reload and New City reset it; no file, save, or checksum is written), and the EN/DE indicator plus bounded a11y copy lives under `base.ui.advisor.history.sort.*`. Contract: `ADVISOR_HISTORY_SORT status=ok checks=<n> default=1 newest=1 oldest=1 severity=1 advisor=1 name=1 tie=1 display=1 export=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_advisor_history_sort.sh`, two identical isolated runs).

Pick the profile with the `--profile <id>` user argument (the args after `--`)
or the `TOWNSMITH_PROFILE` environment variable; the flag wins. Ids are
lowercased and sanitized to `[a-z0-9_-]{1,32}`. `Work_1` becomes `work_1`;
anything else, including `../evil`, falls back to `default`. An existing
install keeps its legacy `user://settings.cfg` as `default` — it is never
copied or moved. A named profile starts from built-in defaults on first use,
and its directory is created lazily by the first save (a load never creates
it).
Pick the profile with the `--profile <id>` user argument (the args after `--`),
the `TOWNSMITH_PROFILE` environment variable, or the main-menu **Profile**
picker's persisted preference (`user://profile.cfg`), in that order; the flag
wins. An empty environment variable counts as unset and does not hide the saved
preference. Ids are lowercased and sanitized to `[a-z0-9_-]{1,32}`. `Work_1`
becomes `work_1`; anything else, including `../evil`, falls back to `default`.
An existing install keeps its legacy `user://settings.cfg` as `default` — it is
never copied or moved. A named profile starts from built-in defaults on first
use, and its directory is created lazily by the first save (a load never
creates it).

The main-menu **Profile** row sits before **Settings** and opens a local
picker: it shows the active id, cycles `default` plus valid directories under
`user://profiles/<id>` sorted ascending, and creates a profile whose trimmed,
lowercased name uses the same `[a-z0-9_-]{1,32}` rule (blank, invalid, or
over-long names refuse with a localized hint; an existing name selects it;
creating writes only the preference, never a directory or copy). Selection
persists atomically through `user://profile.cfg.tmp` → `user://profile.cfg`,
retargets main-menu Settings to the new profile's paths/values immediately, and
is picked up by future scene launches and restarts. Settings, saves, and
blueprints are never copied or rewritten. A missing, unreadable, malformed,
wrong-version, or invalid preference file falls back to `default`. If
`--profile` or a non-empty `TOWNSMITH_PROFILE` is present, the picker shows the
profile as locked, disables cycle/create, and refuses in-menu changes without
overwriting the persisted preference.

The same picker deletes an inactive saved named profile. A focusable **Next
delete target** cycle selects `default`, any discovered profile, or the active
id; **Profile to delete: `<id>`** and its note explain why **Delete profile**
is disabled for `default`, the active profile, or a locked launch override.
Pressing Delete opens a confirmation modal with **Cancel** focused by default;
Cancel/`Esc`/pad `B` close it without deleting and restore focus to **Delete
profile** (D-pad/Tab wrap Cancel ⇄ Delete profile), while Confirm calls
`Profile.delete_profile(id)`, removes only that profile folder recursively,
refreshes the list, keeps the active profile and `user://profile.cfg`
unchanged, resets the target to `default`, and focuses the delete target
cycle. Switching active away first makes a formerly active named profile
deletable. `Profile.delete_profile(raw)` normalizes with `normalize_new` and
refuses `default`, the active profile, invalid/traversal-like ids, and
non-directories; a missing directory is clean/idempotent (`removed`/`missing`
statuses), and global saves, slots, crash reports, and the preference are
never touched. The profile overlay scrolls like Settings at 150% UI scale and
under long pseudo-localized strings.

The same picker renames an inactive saved named profile. A focusable **Next
rename target** cycle selects `default`, any discovered profile, or the active
id; the new name is validated with `Profile.normalize_new`, and **Rename
profile** opens a Cancel-first confirmation modal (**Cancel** focused by
default). Blank, invalid, or over-long names and `default`, the active
profile, an existing target, a missing source, a non-directory source, a
symlinked path, or a locked launch override are refused with localized
reasons and no mutation; Cancel/`Esc`/pad `B` close without moving anything
and restore focus. Confirm calls `Profile.rename_profile(from, to)`, which
atomically renames only `user://profiles/<from>` to `user://profiles/<to>`
(`DirAccess.rename_absolute`), preserves every file byte-identically, never
copies or synthesizes default legacy files, saves, blueprints, slots, or other
profiles, rejects symlinked roots/entries, and updates `user://profile.cfg` to
the new id only after a successful move when the unlocked preference points at
that inactive profile (rolling back the folder if the preference write fails).
Discovery, the profile list, rename target, delete target, and focus refresh
immediately; `Profile.validate_rename` performs the same checks without
mutation, and profile discovery/deletion also ignore or refuse symlinked
entries. Headless contract: `PROFILE_RENAME status=ok checks=<n> success=1
cancel=1 refuse=1 preserve=1 list=1 focus=1 pad=1 i18n=1 readonly=1` and
`PROFILE_RENAME_SMOKE status=ok` (`scripts/smoke_profile_rename.sh`, isolated
temp `XDG_DATA_HOME`).

```bash
# Default profile (legacy paths; unchanged)
godot --path godot

# Named profile
godot --path godot -- --profile work
TOWNSMITH_PROFILE=work godot --path godot
```

The `MenuSettings` helper (`godot/menu_settings.gd`) owns the schema. It writes only the keys it owns, preserves unrelated sections on an audio-only save, and falls back to defaults when a value is missing, out of range, or from a future file version.

The editor objective card uses the same profile layout for its own state file (`onboarding.cfg`): the `default` profile keeps the legacy `user://onboarding.cfg`, and a named profile writes `user://profiles/<id>/onboarding.cfg`. It stores `[onboarding] objective_card_dismissed`, `[objectives] completed` (row ids such as `placed`/`built`), and `[objectives] minimized`. A missing file is a first run. Completion is sticky across restarts, Minimise/Expand persists, and **Help → Reset objectives** removes the file and re-arms the card; the reset asks for confirmation only when a row was already completed. **New City** clears the live profile's file too, so a fresh campaign starts the card over. The editor's card maps completion to the signals it actually owns (a blueprint load/library insert and the first committed edit); the move-in row has no editor population source and stays pending there rather than guessing a world value (`OBJECTIVE_CARD ... persist=1 complete=1 reset=1 first=1`).

```ini
[settings]
version=1

[audio]
master_volume=80
muted=false
sound_cues=true
sound_cue_volume=80

[display]
window_mode="windowed"
vsync=true
fps_cap=0
ui_scale=1.0

[accessibility]
ui_theme="dark"

[privacy]
crash_reports="ask"

[notifications]
construction="banner_history"
economy="banner_history"
citizens="banner_history"
multiplayer="banner_history"
system="banner_history"

[gameplay]
zone_auto_grow=false
```

## 2. Display settings

| Setting | Values | Behavior |
|---|---|---|
| Window mode | `windowed`, `fullscreen`, `borderless` | Live preview; Save applies and persists; Cancel restores and re-applies; headless runs do not touch the display. |
| VSync | On / Off | Applies `DisplayServer.window_set_vsync_mode`; persists with the other display settings. |
| FPS cap | Off / 30 / 60 / 120 / 144 / 240 | Applies `Engine.max_fps`; unknown values sanitize to Off. |
| UI scale | 100% / 125% / 150% / 200% | Sets `SceneTree.root.content_scale_factor`, so menus, HUD, and the 3D view scale together. A stored value above 200% clamps to 200% on load. |
| UI theme | Dark / Light / High contrast | Chooses the design-system token set applied as the root theme (docs/13 §7). Dark is the default long-session look; Light is the accessibility variant with light surfaces and dark ink, and its amber accent family is darkened to keep WCAG AA; High contrast uses pure black/white surfaces, white text and borders, and a boosted amber accent, with primary text at WCAG AAA (21:1) and muted/faint text still ≥ 7:1 on the black surfaces. The preview re-applies the theme live through the `UiTheme` autoload, **Cancel** restores the mode snapshot taken on open, **Reset defaults** returns Dark, and only **Save** persists it as `[accessibility] ui_theme` in the active profile's `settings.cfg`. Unknown or hand-edited values fall back to Dark. It changes presentation only: no save, simulation, or checksum is touched. |
| Camera sensitivity | 0.25x–3.0x (step 0.05) | Shared mouse-look multiplier for the editor/architect camera. |
| Invert Y | On / Off | Flips vertical look only. |
| Camera view presets | `Ctrl+1`–`4` store, `Shift+1`–`4` recall; gamepad `LB`/`RB` + D-pad | Four Mayor-camera views per save slot, stored in the world's `world_settings.cfg` beside the slots. Storing over a slot overwrites it without a confirmation and shows `View N saved`; an empty slot is a no-op. Recall eases for ~250 ms and snaps instantly under Reduced motion. The actions are registered as `camera_view_store_1..4` / `camera_view_recall_1..4` for a future rebinding UI. The pause menu adds a focusable **Copy views** / **Export views** pair after the camera rows (Enter/Space/A/click, D-pad, Ctrl+C while focused) backed by the read-only `camera_presets.gd` export model: every modeled view of the active slot in deterministic slot/view order independent of the camera and focus, localized 11-column TSV header (slot, view, name, target X/Y/Z, yaw, pitch, distance, state, reason), `—` plus a localized Missing reason for empty or invalid fields, TSV quoting for tabs/newlines/quotes/backslashes, clipboard through the seam (headless records the exact text and reports unavailable), and an atomic `.tmp` + rename write to `user://exports/camera_presets.tsv` with 1,024-row / 1 MiB caps and honest empty/oversize/IO-failure refusals. Status and a11y copy stay bounded, and copy/export never store, recall, clear, or change a preset, the camera, the settings file, or the save. |
| Edge scroll / Zoom to cursor | On / Off (both default Off) | Pointer camera behaviours in `[gameplay]` (`camera_edge_scroll`, `camera_zoom_to_cursor`). Edge scroll pans while the pointer is in the 8 px screen-edge band: the interior is a dead zone, the ramp is capped at the camera's existing `move_speed_mps`, and nothing runs while a modal is open, the pointer is captured, a mouse button is held, or a LineEdit/TextEdit owns focus. Zoom to cursor keeps the ground point under the pointer fixed across a wheel zoom by shifting the orbit target, still inside the 10–420 m clamp. Both rows appear in the main-menu Settings overlay (Save persists, Cancel restores, Reset defaults turns both Off) and in the pause menu (keyboard/gamepad reachable after Mute; a change applies live to the running camera and persists immediately). Both are read by `mayor_camera.gd` at `_ready` and re-synced from the live statics while the world runs; Off/Off is exactly the shipped keyboard pan and centre zoom, and neither value reaches simulation, saves, or checksums. |
| Time controls (D-021) | `time_pause` / `time_1x` / `time_2x` / `time_4x`, defaults `Space` / `1` / `2` / `4`; pad `Back` focuses the cluster, then A/D-pad + A | Bottom-centre HUD cluster with `Day N · HH:MM`, Pause, 1×/2×/4×, and a visible paused banner. The four keys are rebindable per profile under `[actions]` in `input_bindings.cfg`; the world reads the live map, and Settings / Controls overlay / `?`/F12 controls help / keybind profile Export/Import follow it. Keys are ignored while a text field owns focus or a modal/photo overlay is open, and speed keys are ignored in lot mode (zone keys remain); camera-preset modifiers keep precedence. Pause is a design freeze: construction and citizen ticks stop, but camera, place/remove, and build continue. Loss of window focus auto-pauses; focus return never resumes. Choosing a rate is an explicit resume. Reduced motion is unaffected because the cluster has no tweens. In server mode the host feeds the authoritative state: a client without `time.control` is read-only, the vote button appears only when the host reports a vote is possible, and an admin press emits the existing `time_control` command instead of changing local time; bound keys route through the cluster with the same rules. |
| Movement keys | WASD / Arrow keys / Custom | Shared by the editor and world cameras; stored in the active profile's `input_bindings.cfg`. |
| Rebind movement keys | Button | Captures Forward → Back → Left → Right in order; reserved keys and duplicates are rejected, Esc cancels the sequence. |
| Day/night cycle | On / Off | Animates the sun/moon directional light, ambient colour, and a procedural `ProceduralSkyMaterial` sky gradient (dawn → day → dusk → night, with a readable ambient floor) from the same simulated clock the HUD prints. On is the default; **Off** pins every visual value at noon, the readable "stop the sky moving" counterpart to Reduced motion. Exposed as the **Day/night cycle** Settings row in the shared Settings panel (keyboard/gamepad focus stop, live preview, Cancel/Reset, Save); stored as `[gameplay] day_night` in the active profile's `settings.cfg`; a missing or hand-edited non-bool value falls back to On. Pause freezes the cycle because it freezes the clock; photo mode freezes the simulation but its `Z`/`X` (pad **LB**/**RB**) scrub stages the presentation clock for photos even while Off, and exiting restores the pinned/live day/night state. Simulation rate, save data, and checksums are untouched. |
| Weather visuals | On / Off | Draws the visual rain/snow particle layer around the camera, with a deterministic type, intensity, and horizontal wind vector from the simulated day, season, and `SEED`. Wind slants rain streaks (velocity-aligned quads) and drifts snowflakes horizontally, stays neutral when clear/disabled, and never reads RNG state or the wall clock. On is the default; **Off** hides every particle and suppresses the wet-surface shading (restoring the shared road/terrain material baseline exactly), while keeping the forecast, so re-enabling needs no reload. The F1 **Season & weather** section's appended **Wind** row shows the deterministic day/seed direction (compass or Calm) and localized m/s speed from the additive read-only `wind_x`/`wind_z`/`wind_speed` payload fields; while Off it still shows that deterministic forecast and explicitly says `Weather visuals: Off · deterministic wind still shown.` Exposed as the **Weather visuals** Settings row in the shared Settings panel (live hide/show, Cancel/Reset, Save); stored as `[gameplay] weather_visuals` in the active profile's `settings.cfg`; a missing or hand-edited non-bool value falls back to On. D-021 pause freezes the live particles in place (preserving the applied wind) and holds wetness; photo mode keeps particles animating but freezes wetness with the simulation clock; Reduced motion adds no branch. Wetness follows a deterministic rule over simulated time (`godot/wet_surface.gd`): rain adds 0.25 × intensity per second, snow 0.10, clear/negligible precipitation dries at 0.20/s to exactly 0, sustained rain caps at 1.0; material blending darkens albedo, lowers roughness, and adds bounded metallic sheen in place. Presentation only: simulation rate, save data, and checksums are untouched. Headless contracts: `WET_SURFACE status=ok checks=35 dry=1 wet=1 ramp=1 dryout=1 off=1 photo=1 restore=1 readonly=1 i18n=1` (`scripts/smoke_weather_wet_surface.sh`) and `WEATHER_WIND_ROW status=ok checks=130 direction=1 speed=1 calm=1 off=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_weather_wind_row.sh`). |
| Weather affects simulation | On / Off | Applies the deterministic weather forecast to the simulation: rain slows construction to 75%, snow to 60%, and winter raises residential heating demand to 135%; clear days are neutral. On is the default; **Off** keeps construction speed and heating demand exactly neutral, while the F1 **Wind** row keeps showing its deterministic forecast with `Weather affects simulation: Off · wind is presentation only.` Exposed as the **Weather affects simulation** Settings row in the shared Settings panel (live preview on the next simulated tick, Cancel/Reset, Save); stored as `[gameplay] weather_affects_sim` in the active profile's `settings.cfg`; a missing or hand-edited non-bool value falls back to On. Simulation modifiers only: save data and checksums are untouched. |
| Auto-grow | On / Off (default Off) | When On and the simulation is actually running (not D-021 paused, pause overlay, photo mode, loading, or empty), attempts one ready painted zone cell per full simulated game day (60 simulated seconds) through the existing normal placement/charge/escrow/construction/ledger/toast handler (`_on_zone_growth_requested`); at most two cadence slots are consumed per construction tick and excess backlog is dropped so long frames never run away, and refusals stay enabled with no spend until the next cadence. Load/new city/restart/pause/resume/photo entry/exit and toggle changes reset the debounce so a save loaded with the toggle On never backfills missed days; no attempt happens while paused or in photo mode. Toggled from the focusable **Auto-grow** control in the F1 **Zone growth** section (keyboard Enter, pad A/Left/Right, polite live-region announcement, EN/DE labels, bounded pseudo a11y names, Reduced motion instant, HUD status line while On); stored per profile as `[gameplay] zone_auto_grow` in `settings.cfg` (missing/wrong-typed values fall back to Off; writes only this key so unsaved Settings previews stay intact). Out of the box Off keeps the world manual-only with no save field or checksum change. |
| Zone growth Copy / Export TSV | Focusable **Copy** / **Export TSV** actions (Ctrl+C, Enter/Space/A, Left/Right pair switch) | Adds Copy and Export TSV to the F1 **Zone growth** section only while the dashboard is open and modeled growth data exists. Exports the full modeled summary, every evaluated cell in deterministic `(x, z, kind)` order (including blocked and unavailable fields with `—` plus localized `Missing` reasons), and the plan/candidate rows only when present, with 36 locale-labeled columns, TSV escaping, a deterministic trailing newline, 1,024-row / 1 MiB caps, and atomic `.tmp` + rename to `user://exports/zone_growth.tsv`. Headless copy records the text and reports the unavailable clipboard; empty/closed/unavailable/oversized/IO-failure refusals are localized and non-mutating. Actions join the pad ring after Auto-grow (Left/Right switch the pair, Up returns to Auto-grow, Down leaves the section), Esc/B and photo-mode hiding/refusal are unchanged, status and polite live announcements stay bounded (≤160/≤120), a11y names/descriptions stay ≤120/240 after pseudo expansion, no tween is added, and no store, checksum, or save byte changes. EN/DE keys under `base.ui.zone_growth.*` (111 per locale; world table 4792); contract `ZONE_GROWTH_EXPORT status=ok checks=264 copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_zone_growth_export.sh`). |
| Screen reader announcements | Off / Polite / Assertive | Announces every toast through a dedicated live region. **Polite** (default) announces informational and completion toasts politely and errors assertively; **Assertive** makes every announcement assertive; **Off** queues and announces nothing. Stored as `[accessibility] toast_announcements` in the active profile's `settings.cfg`; unknown values fall back to Polite. The live region itself is 1×1, zero-alpha, focusless, and pointerless. |
| Screen reader verbosity | Minimal / Normal / Verbose | Orthogonal second filter on the same live region, stored as `[accessibility] toast_verbosity` beside the mode. **Minimal** keeps errors and focus-critical toasts (any toast that anchors a camera target) and drops warnings, routine confirmations, and ordinary info. **Normal** (default) is exactly the chatter that shipped before the setting. **Verbose** also announces routine confirmations: `View N recalled` after a camera-preset recall and the photo filter caption after `G`. **Off** always wins over every level, an error is never filtered, and a dropped line is counted but never queued. Unknown values fall back to Normal. |
| Reduced motion | On / Off | Snaps camera easing, the settlement-follow weight, the campaign intro, and every `UiMotion` UI transition (pause open/close, restart dialog, campaign panel reveal, first-hour guide reveal) to their final state. Off keeps the shipped animation; UI transitions are capped at 150 ms. |

| Rebind actions | Button | Opens a list of Build, Rotate, Delete, Snap, Camera preset 1, Camera preset 2, Pause / resume, Speed 1×, Speed 2×, and Speed 4× with their current keys. Each row captures one key; duplicates and reserved keys (Esc, Tab, Enter, F1-F12, gamepad buttons) are rejected, Esc cancels, and **Reset actions** restores the defaults. A key owned by another rebindable catalog action or a movement scheme key in a shared context is refused with that action named (see §5). Stored under `[actions]` in the active profile's `input_bindings.cfg`, so an older file without that section loads the defaults. The editor reads Build/Delete/Snap; the world reads Build/Rotate/Delete and the four time controls from the same map; the camera preset slots persist but have no camera handler yet. The four time actions default to Space / 1 / 2 / 4 and preserve the pad cluster Back/A/D-pad path and hints. |
| Rebind gamepad buttons | Button | Opens nine non-movement pad rows: Build / place (`A`), Rotate (`X`), Delete / bulldoze (`MISC5`), Snap (`RB`, editor only), Blueprint library (`Y`), Focus details (`RB`, world only), First-hour guide (`R3`), Focus time controls (`Back`), and Pause / save (`Start`). Defaults preserve every shipped world/editor mapping: `Delete` uses the previously unbound `MISC5` because every standard face/D-pad/shoulder/stick button already owns a shipped action, while editor-only `Snap` and world-only `Detail` share `RB` across disjoint contexts. Each row captures the next pressed gamepad button (stick motion never binds); Esc/B cancels, a deterministic delta timeout (8 simulated seconds, never wall-clock) cancels, duplicates inside a shared context and reserved/navigation buttons (`B`, D-pad, `L3`, `Guide`) are refused with the owning action named, and **Reset gamepad buttons** restores defaults. Stored under `[pad_actions]` in the active profile's `input_bindings.cfg`, so an older file without that section loads defaults. World and editor dispatch read the live map on the next input with no restart and old defaults become inert; keybind conflicts gains the Gamepad group, keybind profiles carry the `pad_*` rows, and both controls references show the live buttons. Keyboard handling is unchanged. |
| Keybind profiles | Export / Import | Writes the current keyboard and gamepad bindings as a versioned JSON in the active profile folder and imports one back, including the four rebindable time actions under `[actions]`/their catalog ids and the nine `pad_*` button rows. Import validates the format, version, action names, event kinds, action event shape, and a SHA-256 seal before touching anything, applies atomically with rollback, and reports post-import conflicts without blocking. Older exports missing `pad_*` rows still import with the shipped pad defaults. Invalid files change nothing and name the reason. **Import** opens a modal picker listing up to 32 saved profiles deterministically: valid profiles first (case-insensitive name then file), invalid files last and marked with the localized reason, plus an honest empty state and a truncated-count status above the cap. **Cancel** is focused by default, Esc/pad **B** closes only the picker and restores focus to **Import**; rows and Cancel form a closed keyboard/pad ring. Choosing a valid row applies it, refreshes conflicts/status, closes the picker and restores focus; an invalid row reports its localized code reason in the picker status and leaves bindings untouched. No transition (Reduced-motion safe), bounded EN/DE a11y names/descriptions. The same profiles area also carries read-only **Copy** / **Export TSV** actions for the active profile's whole binding catalog (see §2.4). Headless contract: `KEYBIND_IMPORT_PICKER status=ok checks=<n> list=1 select=1 cancel=1 invalid=1 focus=1 pad=1 i18n=1` (`scripts/smoke_keybind_import_picker.sh`). |
| Reduced motion | On / Off | Snaps camera easing, the settlement-follow weight, and the campaign intro to their final pose. Off keeps the shipped animation. |
| Color mode | Off / High contrast / Protanopia / Deuteranopia / Tritanopia | Remaps UI accent/error/success/warning/selection colors, the editor accent colors, world overlay palettes, and the read-only minimap markers/lines; stored as `[accessibility] color_mode` in `settings.cfg`. |
| Autosave | Off / 30 seconds / 5 minutes / 15 minutes | World autosave cadence; stored as `[gameplay] autosave_seconds`. Default 30 seconds preserves the pre-setting behaviour. A change applies to the running world immediately through the shared `MenuSettings.autosave_bus` (the timer restarts from zero), `Off` disables future ticks without cancelling an in-flight write, and only **Save** persists the value. The main menu shows the same row **disabled** with an inline explanation until a city is open; the pause menu exposes it enabled. |
| Save slot sort | Name / Population / Age / Saved | Picker display order; stored as `[gameplay] slot_sort`. Population, Age, and Saved (save-file modification time) sort descending, missing files or invalid stats go last, ties fall back to slot number, and a hand-edited unknown value falls back to Name. Display-only: it never rewrites a save or sidecar. `SLOT_SORT status=ok name=1 population=1 age=1 saved=1 missing=1 persist=1`. |
| Save slot metadata | Display-only sidecar | `slot-N.info.json` additively records `city_age`, `city_tier`, `completed_buildings`, and `placement_count` beside population/day and `thumbnail_pose`. Cards show localized `Age · Tier · Buildings` with `—` for legacy/malformed/wrong-typed fields, the a11y description appends the same details, and sorting stays on `population`/`age_days`. Writes are atomic, preserve camera/unknown metadata, and never change the save JSON/checksum; `SLOT_METADATA status=ok checks=27 age=1 tier=1 buildings=1 legacy=1 fallback=1 a11y=1 pad=1 i18n=1` and `SLOT_METADATA_WRITE status=ok checks=24 manual=1 pause=1 async=1 save_as=1 pose=1 atomic=1 fields=1` (`scripts/smoke_slot_cards.sh`). |
| Save slot content-pack badge (Wave 106 Task 15) | Display-only sidecar | `slot-N.info.json` records live-pack identity from the read-only bounded save header as `content_pack_id`, `content_pack_version` (when the header has `pack_version`, e.g. server v3; bridge D-034 v2 has no version member), and optional `content_pack_checksum` (`pack_checksum` bridge / `documents_checksum` server). Base-only saves omit all three keys so legacy sidecar bytes stay unchanged on refresh; malformed/missing/oversized headers and invalid sidecar values drop the fields gracefully. All info writes refresh identity from the save header without loading or mutating the save; rename, copy, repair previews, and backup restore preserve the keys. Picker row detail/a11y and TSV export show localized `Pack <id> <version>` / `Pack <id>` (German `Paket ...`) or `—` plus `pack unavailable` / `Paket nicht verfügbar` when absent, sourced only from the sidecar; TSV has 18 columns with Pack before Missing. EN/DE keys under `base.ui.menu.slots.*` (`pack_badge`, `pack_badge_no_version`, `export.column.pack`, `export.missing.pack`; current world floor `LOCALE_CHECK editor=399 world=7982 content=34 missing_de=0 status=ok`). Contract: `SAVE_PACK_BADGE status=ok checks=67 base=1 live=1 version=1 checksum=1 omit=1 refresh=1 invalid=1 copy=1 repair=1 restore=1 picker=1 missing=1 export=1 i18n=1 pseudo=1 a11y=1 readonly=1` + `SAVE_PACK_BADGE_SMOKE OK ...` (`scripts/smoke_save_pack_badge.sh`, registered). |
| Clear thumbnails | Button | Maintenance, not a persisted setting. Asks for confirmation, then removes every cached slot preview (`slot-N.thumb.png` and its `.corrupt` quarantine) from `user://world_placement/slots/`. Saves, names, population/day sidecars, sort preference, and settings are untouched; rows fall back to placeholders until the next save or **Repair previews**. Thumbnails are local-only: they are written beside the save, never inside the save JSON, and never enter a save checksum. |
| Crash reports | Off / Ask / Always | Stored as `[privacy] crash_reports`; **Ask** is the default. **Off** makes `scripts/crash_report.sh` write nothing and print `CRASH_CONSENT skipped=1 reason=off`. **Ask** and **Always** capture locally after a crash. There is no telemetry or upload path; see [[107 - Privacy and Crash Consent]]. A manual pause-menu **Report a problem** bundle follows the same setting but is never blocked: Off writes only `manifest.json`, Ask asks once per bundle, and Always includes the save and logs. |
| Reset defaults | Button | Restores every setting in the preview; Save persists, Cancel still restores the opening snapshot. |

> [!note] Manual bug bundle vs crash capture
> The pause menu's **Report a problem** action (`godot/bug_bundle.gd`) is a player-initiated local bundle, not an automatic crash report. It writes one folder under `user://reports/<timestamp>/` (override the root with `TOWNSMITH_REPORT_DIR`), reveals the absolute path, and never uploads. It reuses `[privacy] crash_reports`: **Off** still writes the bundle but excludes the current save and logs, **Ask** adds one per-bundle checkbox, and **Always** includes both. The 64 MiB save bound, redaction, atomic publish, and reproducibility rules are in [[107 - Privacy and Crash Consent]] §8. Headless evidence: `BUG_BUNDLE status=ok checks=118 write=1 manifest=1 redact=1 consent=1 bounds=1 pad=1 stable=1`.

The Settings overlay previews every change immediately. **Cancel** restores the snapshot taken when the overlay opened; **Save** persists and leaves the preview in place. Audio-only saves do not overwrite display values.

### 2.1 Notification categories

Five per-profile categories control the transient toast line and the
pause-overlay history independently. They live under `[notifications]` in the
same `settings.cfg`; a missing key, an unknown token, or the wrong type falls
back to **Banner + history**, so a hand-edited file cannot crash startup or
silently hide failures.

| Category | Default | Off | Banner | Banner + history |
|---|---|---|---|---|
| Construction | Banner + history | No banner, no history row | Banner only | Banner and history |
| Economy | Banner + history | No banner, no history row | Banner only | Banner and history |
| Citizens and needs | Banner + history | No banner, no history row | Banner only | Banner and history |
| Multiplayer and chat | Banner + history | No banner, no history row | Banner only | Banner and history |
| System and errors | Banner + history | No banner; **errors still keep history** | Banner only; errors still keep history | Banner and history |

The world's toast sink consults the live dictionary on every event, so a
change applies to the next toast without a restart. **Banner** deliberately
writes no history row; **Banner + history** records one. Errors are treated as
System/errors even when a caller labels their flavour differently, so an error
is never fully silenced: with banners Off it is still recallable in
**Notifications**. Cancel restores every category to the opening snapshot and
Reset restores the defaults; only **Save** persists the section. Headless
evidence: `TOAST_PREFS status=ok checks=83 banner=1 history=1 off=1 errors=1 persist=1 apply=1 pad=1`.

City age transitions (Wood → Masonry → Industrial → Modern → Information) are
informational **System and errors** announcements. **Off** suppresses the
banner, history row, and live-region text while the edge still advances, so
turning notifications back on never replays an old age; **Banner** shows and
announces the line without a history row; **Banner + history** records one row.
The baseline is seeded silently on load/resume/New City, the poll is skipped
while the D-021 pause or photo mode freezes the clock, Reduced motion never
gates the text, and no save field is written (`AGE_TRANSITION status=ok
checks=<n> edge=1 baseline=1 once=1 jump=1 pref=1 history=1 readonly=1
i18n=1`; `scripts/smoke_age_transition.sh`).

### 2.1 Main-menu settings surface

The front-end **Settings** row opens the same panel the pause menu points at, with no world, profile scene, or slot picker loaded. It carries display, audio, language, accessibility (including the Dark/Light/High contrast **Theme** row), environment (day/night cycle, weather visuals, weather affects simulation), crash consent, movement scheme, per-action keyboard rebind rows, per-action gamepad button rebind rows, and a **Controls reference** button that reopens the world's read-only key list (`?`/F12) without a city. Every change previews live (volume/mute on the Master bus, window mode, VSync, FPS cap, UI scale, colour mode, language strings in the menu behind the overlay); **Save** writes the active profile and **Cancel** restores the pre-open snapshot and re-applies the restored language strings. Esc/B cancels and returns focus to the Settings button that opened the panel.

Rows that cannot show their effect without a city are kept visible and disabled instead of hidden, so the menu matches the in-game panel:

| Row | In the main menu | In the pause menu |
|---|---|---|
| Autosave cadence | Disabled with the localized explanation "Autosave runs while a city is open; change it in the pause menu." Skipped by Tab/D-pad focus and untouched by **Reset defaults**. | Enabled; a change hot-swaps the running timer. |
| Edge scroll / Zoom to cursor | Enabled; previews live, **Save** persists, **Cancel** restores the snapshot, and **Reset defaults** returns both to Off. | Enabled; focus follows Mute, Left/Right or Enter/A toggles, the change applies live and persists immediately. |

This mirrors the pause menu's own disabled **Settings** row, which explains that the full panel lives in the Main Menu. Opening the panel fades in through `ui_motion.gd` (120 ms); with **Reduced motion** On the overlay is fully visible in the same frame with the first row already focused.

Headless contract: `scripts/smoke_menu_settings.sh` runs with `--profile menu_settings_smoke`, writes only `user://profiles/menu_settings_smoke/`, removes it again, and prints `MENU_SETTINGS status=ok checks=26 open=1 cancel=1 persist=1 disabled=1 focus=1 language=1 instant=1`. A run without that profile refuses to write anything.

### 2.1 Settings export and import

The Settings overlay also carries focusable **Export settings** and **Import settings** controls after **Controls reference**, backed by `godot/settings_profiles.gd`. Export writes a deterministic `townsmith.settings` v1 JSON document to the active profile's default export path (the path is injectable for tests): `user://exports/settings_profile.json` for the legacy `default` profile and `user://profiles/<id>/exports/settings_profile.json` for named profiles, so profiles never overwrite each other's exports; the main menu updates this path whenever the active profile changes using an atomic sibling `.tmp` rename, a 64 KiB cap, localized status on success or IO failure, and deterministic overwrite. The document holds only the 30 `MenuSettings`-owned keys across `audio`, `display`, `input`, `ui`, `accessibility`, `gameplay`, `privacy`, and `notifications`; keybind profiles, saves, blueprints, unknown sections, and private data are never included. Canonical sorting/compact full-precision JSON defines a SHA-256 checksum over the `format`/`version`/`settings` body; the file itself is sorted pretty JSON with a trailing newline. Import reads and validates the whole file before any mutation: bounded size, strict UTF-8, JSON object, exact top-level and section/key sets, format `townsmith.settings`, version `1`, checksum, and every value type/range matching `MenuSettings` (`0..100` volumes, option lists, quantized camera sensitivity, exact `UI_SCALE_PERCENTS`, canonical available language/locale ids, booleans not coerced). Missing or malformed data is refused with a stable code (`io`, `size`, `encoding`, `schema`, `format`, `version`, `checksum`, `missing`, `unknown`, `type`, `range`) and never repaired into defaults; version failures report the actual received version, unavailable locales are refused, and live settings, controls, focus, and the settings file remain byte-identical. A valid file opens a Cancel-first confirmation naming the imported count, source path, and full checksum; Cancel/Esc/pad `B` closes it without mutation and restores focus to **Import settings**. Confirm applies all settings atomically (including language/live previews), persists through the existing `MenuSettings.save_to` active-profile path, rolls live values and controls back if apply/save fails, restores the exact pre-import settings file bytes if persistence already ran, updates the overlay's Cancel baseline, and restores focus to **Import settings**. The row joins the existing search filter and closed keyboard/pad ring, stays localized EN/DE/pseudo with bounded a11y names/descriptions and polite/assertive status, and adds no tween, so Reduced motion is instant. Headless contract: `scripts/smoke_settings_export_import.sh` (`godot/settings_export_import_smoke.gd`, isolated `XDG_DATA_HOME`, `--profile settings_export_import_smoke`) prints `SETTINGS_EXPORT_IMPORT status=ok checks=<n> export=1 import=1 confirm=1 cancel=1 checksum=1 refuse=1 preserve=1 focus=1 pad=1 i18n=1 readonly=1` and `SETTINGS_EXPORT_IMPORT_SMOKE status=ok`.

### 2.2 Pause controls reference

The pause overlay's **Controls** row opens a read-only reference inside the
same modal. It is generated from the live binding model and the global catalog
rather than a copied key table: Camera and Build rows call `input_bindings.gd`
(`key_for`, `key_for_action`), Time rows call `InputBindings.time_key` (the
same live `time_pause`/`time_1x`/`time_2x`/`time_4x` action map), UI rows read
the engine `InputMap`, and the fixed **World** and **Photo mode** rows resolve
their keys through `keybind_conflicts.gd` slots. The six groups are **Camera**,
**Build**, **Time**, **UI**, **World**, and **Photo mode**; every rebindable
action (`forward`/`back`/`left`/`right`, `build`, `rotate`, `delete`, `snap`,
`camera_preset_1`, `camera_preset_2`, `time_pause`, `time_1x`, `time_2x`,
`time_4x`) therefore appears with its current key, and a rebind shows up on the
next open. With a gamepad
connected, a **Gamepad** column resolves the live `[pad_actions]` map for
Build/Rotate/Delete/Snap plus the time-focus hint (`Back, then A` by default)
and movement `Left stick` / time rate hints, so a Settings rebind changes the
displayed button on the next open (or immediately through `refresh()`); the
column is absent otherwise. The separate `?`/F12 controls help adds the same
live **Gamepad** column for Build, Rotate, Bulldoze/Delete, guide, save, and
the time cluster, reading `InputBindings.pad_action_button` on every open and
locale refresh.

The panel opens with focus on a compact **Filter** LineEdit above the list
and resets it to empty. Typing filters the displayed rows live, trimmed and
case-insensitively, across all six groups while matching the raw action id,
localized label, displayed keyboard key, displayed gamepad button (only while
the Gamepad column is present), group id, and localized group title. Results
keep the existing group/action order, empty groups hide, and a localized
`Showing X of 93 actions` count appears while active; zero matches show a
distinct localized no-match state naming **Clear filter**, and the polite live
region announces the count or no-match result. Whitespace-only input is
inactive, **Clear filter** restores the full list, and each open resets the
filter. Filtering is display-only: it never rebinds, writes `InputMap`,
touches settings/saves, or changes the pause state. The read-only filter
controls are EN/DE, bounded for screen readers, and add no Tween, so Reduced
motion remains instant.

The list scrolls with Up/Down, Page Up/Page Down, Home/End, the mouse wheel,
the D-pad, or the left stick and clamps at both ends, including after
filtering. It never changes the tree pause state: the pause overlay already
owns it. Focus moves into the filter field on open; Tab/Shift+Tab and D-pad
Left/Right cycle the closed ring (filter → **Clear filter** when enabled →
**Copy** → **Export TSV** → overlay root), pad `A` activates the focused
action (or focuses the filter from the root), and while the filter owns focus
typed text stays in the field (so `B` edits text rather than closing). Esc
closes from anywhere, keyboard `B` closes when not editing, and pad `B`
always closes, returning focus to the **Controls** row and leaving the city
paused. With **Reduced motion** On the panel appears in the same frame. The
panel is localized EN/DE and every heading/row/filter/action control carries a
bounded screen-reader description.

**Copy** / `Ctrl+C` copies the currently visible (filtered) rows as TSV with
the localized `# <title> — showing ... actions` summary and columns
(Group, Action, ID, Keyboard, plus Gamepad while the pad column is shown);
headless reports an unavailable clipboard status without pretending the OS
clipboard was written. **Export TSV** writes an atomic deterministic
`controls_reference.tsv` under `user://exports/` (temporary sibling plus
rename, bounded rows/bytes, quoted TSV escaping) using the same visible rows.
Empty lists, filter no-matches, oversized lists, and write failures are
refused with localized status and live-region announcements instead of
writing or clobbering an empty file; Copy/Export never touch bindings,
`InputMap`, settings, saves, or the pause state.

Headless contract: `scripts/smoke_controls_overlay.sh` prints
`CONTROLS_OVERLAY status=ok checks=192 actions=93 rebind=1 groups=6 pad=1
scroll=1 focus=1`; it drives the real pause menu, asserts every rebindable
row, simulated Build→`B` and Time Pause→`5` rebinds, live pad bindings
(Rotate→Paddle 1, Delete `MISC5`), the six groups, fixed world/photo keys such
as `Shift+M`, `Shift+B`, `Shift+U`, `Shift+G`, `Shift+T`, `Shift+V`, `Ctrl+B`,
`Ctrl+F`, `Ctrl+E`, `Ctrl+R`, `Ctrl+T`, `Ctrl+F3`, and `P`, pad labels only
while the pad column is forced on, scroll clamps at both ends, Esc/B focus
restoration, an unchanged pause state, closed-panel input passthrough,
Reduced-motion instant-open, and EN/DE a11y bounds.
`scripts/smoke_controls_filter.sh` prints
`CONTROLS_FILTER status=ok checks=251 label=1 id=1 key=1 group=1 empty=1
clear=1 focus=1 pad=1 i18n=1` plus `CONTROLS_FILTER_SMOKE OK`; it covers live
typing by localized label, action id, key text, pad text, and group;
case/trim/whitespace rules; deterministic order and hidden empty groups;
localized count/announcement and no-match copy; Clear and reopen reset;
filtered scroll clamps; Tab/D-pad/A focus ring; Esc/B/pad B close and focus
restore; EN/DE bounds; and unchanged `InputBindings`, `InputMap`, settings,
and pause state.
`scripts/smoke_controls_copy_export.sh` prints
`CONTROLS_COPY_EXPORT status=ok checks=<n> copy=1 export=1 filter=1 empty=1
nomatch=1 pad=1 focus=1 i18n=1 readonly=1` plus
`CONTROLS_COPY_EXPORT_SMOKE status=ok`; it covers full/filtered Copy/Export,
empty/no-match/oversize/write-failure refusals, TSV escaping/header/counts
with optional Gamepad column, atomic deterministic file output and bounds,
headless clipboard fallback, bounded status/live-region announcements,
keyboard/pad/Ctrl+C focus ring behavior, EN/DE/pseudo copy, RTL geometry, and
unchanged bindings/settings/pause state.

### 2.3 Settings rows Copy and Export TSV

The Settings overlay carries a focusable **Copy** / **Export TSV** pair after **Rebind gamepad buttons** and before the keybind profile row. Both actions are read-only presentation over the shared `MenuSettings` export model in `godot/menu_settings.gd`: they export every one of the 30 modeled settings rows in canonical alphabetical section/key order (accessibility, audio, display, gameplay, input, notifications, privacy, ui) with fixed 10 columns (`Section`, `Key`, `Label`, `Value`, `Default`, `Override`, `Disabled`, `Focusable`, `Reason`, `Missing`), localized headers/labels/values/summary lines (`# Settings — 30 rows · 1 disabled · 0 missing` and `# Missing values: 0`), standard doubled-quote TSV escaping for tabs/newlines/quotes, LF endings, and a trailing newline. The table is independent of active search, scroll, focus, locale UI state, and payload dictionary order; staged preview values are exported as the current values, with `Override` comparing them to the modeled defaults. Absent, wrong-type, non-finite, or out-of-range values render `—` with explicit localized `Missing` reasons instead of being sanitized into fabricated defaults; the world-only Autosave row reports disabled/not focusable with its pause-menu reason, and `slot_sort` / `zone_auto_grow` report their modeled panel ownership. Copy records the exact text and reports the unavailable clipboard honestly on headless; Export writes only atomic `user://exports/settings.tsv` (injectable directory/bounds) through a `.tmp` sibling plus rename with 1,024-row / 1 MiB caps. Closed, hidden, empty, unavailable, oversize, and IO-failure paths refuse with localized bounded status/live/a11y text and never create or clobber the export or settings file. The pair joins the closed keyboard/pad ring (Left/Right switch, Enter/Space/A/click activate, `Ctrl+C` copies while Settings owns input), leaves Cancel/Reset/Save and existing focus/search semantics unchanged, stays EN/DE/pseudo bounded (≤120/240 a11y, ≤160 status, ≤120 live), and preserves RTL through the existing overlay direction root. Headless contract: `scripts/smoke_settings_export.sh` (`godot/settings_export_smoke.gd`, isolated `XDG_DATA_HOME`, `--profile settings_export_smoke`) runs twice with identical markers `SETTINGS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 search=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` and `SETTINGS_EXPORT_SMOKE OK ...`.

### 2.4 Keybind profiles Copy and Export TSV

The keybind profiles area carries a second read-only pair below **Export current
keybinds** / **Import**: focusable **Copy** and **Export TSV** actions backed by
the shared export model in `godot/keybind_profiles.gd`. The table has one row
per catalog action for the active profile, sorted ascending by action id, with
13 localized columns: `Profile`, `Scheme`, `Action`, `Label`, `Group`,
`Contexts`, `Rebindable`, `Primary`, `Secondary`, `Gamepad`, `Conflict`,
`Conflict with`, and `Missing`. Action labels come from the same
`keybind_conflicts.gd` catalog the conflict audit and Settings rows use; primary
and secondary are the key slots with their modifier prefix (`Ctrl+`, `Shift+`,
`Alt+`, `Meta+`), gamepad is the pad button label(s), and conflicts name the
other action ids. Unbound optional slots read `None`; an action with no
keyboard slot reads `—` with the explicit localized `No keyboard binding`
reason (the nine `pad_*` rows by default), so nothing is sanitized into a
fabricated key.

The table is independent of the import picker's selection and scroll, the
Settings search filter, scroll position, focus, and locale UI state; dictionary
insertion order cannot change it. It starts with localized summary lines
(`# Keybinds — <profile> · <scheme> · <rows> rows · <conflicts> conflicts ·
<missing> missing` and `# Missing values: <n>`), uses LF endings and a trailing
newline, and quotes fields containing tabs, newlines, carriage returns, or
quotes while doubling backslashes. Copy records the exact text and reports the
unavailable clipboard honestly on headless; Export writes only the atomic
`user://exports/keybind_profiles.tsv` (injectable directory/bounds) through a
`.tmp` sibling plus rename with 1,024-row / 1 MiB caps. Closed, hidden, empty,
unavailable, oversize, and IO-failure paths refuse with localized bounded
status/live/a11y text and never create or clobber the export or a keybind
profile. The pair joins the closed keyboard/pad ring (Left/Right switches,
Enter/Space/A/click activates, `Ctrl+C` copies while the pair owns focus), stays
EN/DE/pseudo bounded, and never mutates bindings, settings, saves, or profiles.

Headless contract: `scripts/smoke_keybind_profiles_export.sh` runs
`godot/keybind_profiles_export_smoke.tscn` twice under isolated
`XDG_DATA_HOME` directories with `--profile keybind_profiles_export_smoke` and
requires identical markers
`KEYBIND_PROFILES_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1
escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` and
`KEYBIND_PROFILES_EXPORT_SMOKE OK ...`.

## 3. Audio settings

| Setting | Range | Behavior |
|---|---|---|
| Master volume | 0–100 | Applied to the Master bus; changes preview live and persist on drag end or Save. Volume 0 gates procedural sound cues before any stream is queued or played. |
| Mute | On / Off | Mutes the Master bus; persists immediately and gates sound cues immediately (zero streams played). |
| Sound cues | On / Off (default On) | Per-profile `[audio] sound_cues` in `settings.cfg`; older files without the key load On. Exposed in both the main-menu Settings overlay (preview, Cancel restore, Save, Reset defaults On) and the pause menu's audio rows (keyboard/pad reachable, applies and persists immediately). Off silences the single procedural cue node (eight deterministic PCM cues, no audio assets) while leaving volume/mute intact. UI focus/confirm/cancel cues play from the pause overlay even while the tree is paused; world cues are suppressed while paused, under the D-021 time freeze, or in photo mode and never replay on load. Cue requests rate-limit and de-dupe on frame/simulated delta, and construction completions use one cue per coalesced batch. Reduced motion adds no cue animation path; Settings opens instantly as before. Bounded EN/DE labels/descriptions (≤120 pseudo-expanded) and polite pause status hold. |
| Sound cue volume | 0–100 (default 80) | Per-profile `[audio] sound_cue_volume` in `settings.cfg`; older files without the key load 80, out-of-range numbers clamp to 0–100, and wrong types fall back to 80. A focusable slider sits beside Sound cues in the main-menu Settings overlay (live preview, Cancel restore, Save, Reset defaults 80) and in the pause menu's audio rows (keyboard/pad Left/Right step by 5 and persist immediately). It adjusts only the procedural cue player's gain (`AudioStreamPlayer.volume_db`), never the Master bus or deterministic PCM bytes; 0 plays an accepted cue at zero amplitude (-80 dB floor), while `sound_cues` Off and Master mute/volume 0 still gate before the player. Bounded EN/DE labels/descriptions and polite pause status hold. |

The pause menu exposes the same audio controls, the autosave cadence row, the **Edge scroll** and **Zoom to cursor** rows, a Save to slot action, and a **Save As…** dialog (three slot rows, name field, Save/Cancel, overwrite confirmation). All of its actions write the same settings/save files. Applying a cadence or camera toggle there reaches the running world immediately and persists on the change, matching the audio model. It also shows a disabled **Settings** row with an explanation: the full display/input overlay lives in the Main Menu, while audio, autosave, and camera rows stay adjustable in place. **Main Menu** asks for confirmation first: Cancel is the safe default, Esc/B cancels, the body names **Unsaved changes will be lost** when the world's dirty flag is set, and confirm calls the main-menu path once without auto-saving.

## 4. Accessibility contracts

These are deterministic headless contracts, not a substitute for a platform screen-reader pass.

| Surface | Marker | What it asserts |
|---|---|---|
| Main menu and Settings | `MAIN_MENU_A11Y`, `MENU_DISPLAY`, `MENU_VSYNC`, `MENU_UI_SCALE` | Focus order, labels, bounded descriptions, display option cycles, cancel restore |
| World live-pack status and cost | `WORLD_LIVE_PACK_SMOKE status=ok checks=<n> ... i18n=1 ...` | Opt-in CLI loads the bridge live pack before UI/ghost setup; HUD identity (`base.ui.hud.live_pack`) and placement-preview price tag (`base.ui.placement_stats.live_price`) are keyed EN/DE with pseudo-locale bounds and never show raw keys; unpriced material refusal is surfaced in the existing modal text (`base.ui.modal.cannot_place` + bridge message) and blocks placement; clearing/switching refreshes the card/HUD/ghost without stale prices; base-only strings unchanged (`scripts/smoke_world_live_pack.sh`; docs/100 B-327) |
| Mod-manager live-pack selection (#1364) | `LIVE_PACK_SELECTION status=ok checks=<n> catalog=1 invalid=1 persist=1 cancel=1 clear=1 reload=1 refuse=1 profile=1 theme=1 rtl=1 focus=1 i18n=1 browser=1 readonly=1`; `WORLD_LIVE_PACK_SELECTION_SMOKE status=ok ... strict=1` | The mod manager lists the bridge catalog (None/base + valid packs; invalid rows disabled with code/message), previews effective identity/definitions or refusal, and persists the single profile-local choice under `[live_pack]` in the active profile settings file (atomic; default profile/mod selection untouched); Apply activates the bridge live slot, Cancel restores, None clears to base, invalid/missing attempts refuse without writing. The live actions include a focusable localized **Content browser** launch button (`open_browser` focus ring id after `live_cancel`; 57 `base.ui.mod_live_pack.*` keys including label/tooltip/a11y name+description; current world floor 7982) that opens `res://content_browser.tscn` over the held bridge live pack via an injectable helper seam, never edits content/saves/settings, mirrors under RTL with LTR text, and fits the 200% 960×540 layout (action buttons stack into two rows; pack rows clip/ellipsize). Rows/actions join the focus ring, mirror under RTL with LTR data, replay Dark/Light/High-contrast roles, stay inside the existing vertical ScrollContainer with clipped rows/autowrapping labels, and use bounded EN/DE/pseudo a11y labels. World startup applies persisted choice before save/UI setup; CLI flags override without rewriting profile; missing/invalid persisted pack fails clearly (`WORLD_LIVE_PACK_SELECTION status=error`) and leaves save/identity untouched (`scripts/smoke_live_pack_selection.sh`; docs/100 B-332) |
| Read-only content browser (Wave 106 Task 4; search/export + mod-manager entry Task 5) | `CONTENT_BROWSER status=ok checks=<n> pack=copper:age version=0.1.0 kinds=6 all=11 parity=1 paging=1 search=1 copy=1 export=1 missing=1 empty=1 error=1 readonly=1 a11y=1 rtl=1 layout=1 locale=1` + `CONTENT_BROWSER_SMOKE OK` | Standalone Control scene over real bridge `content_definitions_json`/`content_definition_json` only; the only filesystem write is the explicit atomic TSV export to `user://exports/content_browser.tsv` (injectable test dir), never live-slot load/clear or save/settings/profile writes. All + six focusable kind buttons; deterministic page size 50 default clamped 1..200; unfiltered cursor back-stack paging with disabled ends and exact-limit/short-page handling; canonical no-duplicate rows with exact single-read parity; details pane shows normalized authored definition JSON bounded to display/tooltip; distinct base/empty/missing/error/bridge-unavailable states; pack header verbatim or explicit base state. Focusable localized search LineEdit filters the whole selected kind via deterministic bridge cursor paging (200-entry pages) up to 1,024 scanned entries, trims whitespace, matches case-insensitively over id/kind/name/pack/version/source/definition JSON, preserves canonical order, resets/relinks paging, surfaces cap truncation honestly, and isolates typing through `ui_focus.gd`; Clear/Escape/Enter and keyboard/pad focus ring work deterministically. Focusable Copy + Export TSV actions serialize the current filtered result set (kind + namespace + search) in canonical `(kind, id)` order with fixed columns `kind,id,name,source,pack_id,pack_version,definition`, `—` missing markers, backslash/tab/CR/LF escaping, injectable clipboard seam, honest headless/refused clipboard, atomic `.tmp`+rename export, 1,024-row/1 MiB caps, and localized bounded status/failure copy for `no_rows`/`rows_cap`/`bytes_cap`/`mkdir_failed`/`open_failed`/`write_failed`/`rename_failed`; export status shows the basename only. 132 EN/DE keys under `base.ui.content_browser.*` (`base.ui.mod_live_pack.*` 57; current world floor 7982), dynamic a11y <=120 chars, live regions, RTL mirror with LTR ids/keys/checksums/search/details/status and exact LTR geometry restore, theme-token replay, no animations/reduced-motion safe, 200% layout fit in EN/DE/pseudo, mod-manager launch entry accessibility/RTL/200%, and read-only no-write evidence (`scripts/smoke_content_browser.sh`, `scripts/smoke_live_pack_selection.sh`, registered; docs/100 B-343) |
| Notification categories | `TOAST_PREFS status=ok checks=83 banner=1 history=1 off=1 errors=1 persist=1 apply=1 pad=1` | Five category rows are focus stops in the Settings ring, EN/DE labels and option text, bounded descriptions, live preview, Cancel restore, Save persistence, and the errors-always-history rule |
| City age transitions | `AGE_TRANSITION status=ok checks=<n> edge=1 baseline=1 once=1 jump=1 pref=1 history=1 readonly=1 i18n=1` | Once-only System announcements name the new age, unlock, and locale-formatted threshold through the existing toast/history/live-region sink; baseline no-replay on load, edge-only upward transitions, final-age-only multi-age jump, paused/photo behavior, System Off/Banner/Banner+history semantics, Reduced motion text, EN/DE strings, pseudo ≤120, and unchanged store checksums/save bytes (`scripts/smoke_age_transition.sh`) |
| Settings rows Copy/Export TSV | `SETTINGS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 search=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | Shared Settings **Copy** / **Export TSV** actions: focusable ring pair with Left/Right switch, Enter/Space/A/click activation, and Ctrl+C; all 30 modeled settings rows in canonical section/key order independent of search/scroll/focus/payload order, 10 localized columns with `—` + localized Missing reasons for absent/invalid fields, TSV quoting/trailing newline, atomic `user://exports/settings.tsv` overwrite with 1,024-row/1 MiB bounds and closed/hidden/empty/unavailable/IO-failure refusals, headless clipboard fallback, bounded status/live/a11y EN/DE/pseudo text, and unchanged settings file/statics/controls/bindings (`scripts/smoke_settings_export.sh`) |
| Keybind profiles Copy/Export TSV | `KEYBIND_PROFILES_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | Keybind profiles **Copy** / **Export TSV** actions: focusable ring pair with Left/Right switch, pad accept, and Ctrl+C while the pair owns focus; all 132 catalog actions in ascending action-id order with 13 localized columns, independent of import-picker selection/scroll, search, scroll, focus, locale UI state, and payload order; `None` for unbound optional slots and `—` + localized Missing reasons for absent primary bindings; conflict state and other action ids; TSV quoting for tabs/newlines/CR/quotes plus doubled backslashes, LF endings, and a trailing newline; headless clipboard fallback; atomic `user://exports/keybind_profiles.tsv` overwrite with 1,024-row/1 MiB caps and closed/hidden/empty/unavailable/oversize/IO-failure refusals; bounded status/live/a11y EN/DE/pseudo text; unchanged bindings, settings file, and saved profiles (`scripts/smoke_keybind_profiles_export.sh`) |
| Keybind conflicts Copy/Export TSV | `KEYBIND_CONFLICTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | Conflict list **Copy** / **Export TSV** actions: focusable pair below the conflict toggle with Left/Right switch, pad accept, and Ctrl+C while the pair owns focus; every catalog conflict in deterministic slot-then-action order with nine localized columns, independent of list selection/scroll/search/focus/locale UI state; `—` + localized Missing reasons for absent action/label/binding/kind/context; TSV quoting for tabs/newlines/CR/quotes plus doubled backslashes, LF endings, and a trailing newline; headless clipboard fallback; atomic `user://exports/keybind_conflicts.tsv` overwrite with 1,024-row/1 MiB caps and closed/hidden/empty/unavailable/oversize/IO-failure refusals; bounded status/live/a11y EN/DE/pseudo text; unchanged bindings, settings file, and saved profiles (`scripts/smoke_keybind_conflicts_export.sh`) |
| Settings before a city | `MENU_SETTINGS status=ok checks=26 open=1 cancel=1 persist=1 disabled=1 focus=1 language=1 instant=1` | Settings button opens the panel with no world, profile-path persistence, Cancel restore, disabled world-only row with an explanation, closed focus ring and Esc return, EN↔DE live switch, reduced-motion instant open |
| Main-menu profile picker | `PROFILE_PICKER status=ok checks=22 show=1 cycle=1 create=1 sanitize=1 persist=1 override=1 isolated=1 pad=1 i18n=1` | Active id shown before Settings; existing profiles discovered under `user://profiles/<id>` plus `default` cycle; sanitized bounded create/validation/persistence; Settings retarget and restart pickup; only `user://profile.cfg` changes (settings/saves/blueprints byte-identical); CLI/env override locks and never overwrites; malformed/future preference fallback; D-pad/A/B focus ring and Reduced-motion instant open; EN/DE/pseudo bounded a11y with polite status (`scripts/smoke_profile_picker.sh`) |
| Main-menu profile delete | `PROFILE_DELETE status=ok checks=39 confirm=1 refuse=1 remove=1 refresh=1 pad=1 i18n=1` | Helper refuses `default`, active, invalid/traversal ids, and non-directories; removes only an inactive named `user://profiles/<id>` recursively; nested symlinks are unlinked without traversing/deleting external targets; missing dir is idempotent; global saves/slots/blueprints and preference stay unchanged; picker disable/report for active/default/locked targets, Cancel-default confirmation modal with Cancel/`Esc`/pad `B` focus restoration, list refresh after confirm, 150% scroll layout, EN/DE bounded a11y (`scripts/smoke_profile_picker.sh`) |
| Main-menu Continue | `MAIN_MENU status=ok buttons=8 focus=new_city checksum=2cf1465e continue=1 disabled=1 newest=1 corrupt=1` | Continue is always first; with no save it is disabled, focus-skipped, and described as `No saved city yet`; with a save it names the city, population, and human-readable age, selects the newest readable slot by the Age rule (skipping corrupt slots), and uses the picker's load hand-off. All-corrupt activation reports inline instead of crashing, and EN/DE strings stay keyed. |
| Mod manager detail Copy/Export | `MOD_DETAIL_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 readonly=1` | English-only developer mod manager: focusable **Copy** / **Export TSV** actions in the detail panel join the ring as `search -> clear -> list -> copy -> export -> errors -> copy_selection -> export_selection -> reload -> live_pack -> live_apply -> live_cancel`; Left/Right, Tab/Shift+Tab, Enter/Space/A, and Ctrl+C (not while Search owns text entry) activate them, focus stays on the action across selection/filter/refresh, and Escape is unchanged. The deterministic 2-column manifest summary covers the selected pack model even when the filter/search hides it, sorts lists ascending, and renders unmodeled hash/files/dependencies as `— [Missing: reason]`. Copy records the exact text headlessly and reports the clipboard unavailable; Export writes atomically to `user://exports/mod_detail.tsv` with 1,024-row/1 MiB bounds and absent/no-pack/empty/unavailable/oversize/IO refusals. Status/live/a11y strings stay bounded and polite; no `mods.cfg`, selection, pack-directory read, or save/wire state changes (`scripts/smoke_mod_detail_export.sh`; docs/06) |
| Campaign panel | `CAMPAIGN_PANEL_A11Y checks=5`; `CAMPAIGN_OBJECTIVES_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | Panel name/description and live-region politeness; focusable **Copy** / **Export TSV** actions export all five fixed objective rows as localized deterministic TSV with `—` + explicit Missing reasons, headless/injected clipboard seam, atomic `campaign_objectives.tsv` (1,024-row/1 MiB caps), bounded polite status/live, focus/pad/Ctrl+C without stealing unfocused shortcuts, photo hide/refusal, EN/DE/pseudo bounds, and unchanged stores/saves/profile (`scripts/smoke_campaign_objectives_export.sh`) |
| Dashboard sections index | `DASHBOARD_INDEX status=ok checks=<n> open=1 jump=1 wrap=1 missing=1 pad=1 tooltip=1 readonly=1 i18n=1` | F1 **Sections** index below the title lists visible sections in real top-to-bottom order; `Home` focuses it (pad Up from Demand also reaches it; Tab/Shift+Tab reach its rows); Up/Down wrap; Enter/A/Space jumps to the first focusable control of an enabled section; hidden panels are omitted and empty/not-focusable sections stay disabled with localized reasons and refuse; long rows clip with an ellipsis and expose their full text as a tooltip plus bounded a11y description while short rows carry no redundant tooltip; Esc/B/pad B close consistently; photo hides/restores and blocks; Reduced motion is instant; EN/DE labels differ with bounded pseudo a11y names/descriptions; jumps/refusals announce politely; stores, save bytes, and checksums stay unchanged (`scripts/smoke_dashboard_index.sh`; docs/100 B-122, docs/57 §5.15) |
| District overview Copy/Export | `DISTRICT_PANEL_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` + `DISTRICT_PANEL_EXPORT_SMOKE OK ...` | Read-only district overview **Copy** / **Export TSV** actions: focusable Copy/Export pair with Enter/Space/A/click activation, Left/Right switching (RTL mirrored), Ctrl+C while the panel owns focus, and preserved list/paging pad routing. Exports every modeled settlement/district row in deterministic ascending settlement-id order independent of selection/list scroll/payload order: localized summary, 41 fixed columns covering settlement identity/ownership/membership, district state/radius/population/housing/jobs/needs/buildings, zone mix counts/total, smallest-id containing policy fields, and Missing; `—` plus explicit localized Missing reasons for absent/wrong-type/non-finite/negative fields (including unowned/no containing policy); standard TSV quoting/LF/trailing newline; headless clipboard fallback; atomic `user://exports/district_panel.tsv` overwrite with 1,024-row/1 MiB caps, injectable directory/bounds, directory/slash targets, and closed/hidden/empty/unavailable/oversize/IO refusals; bounded ≤160 status and ≤120 polite live announcements; EN/DE/pseudo labels, headers, statuses, and a11y names/descriptions ≤120/240; unchanged panel selection, stores, checksums, and save bytes (`scripts/smoke_district_panel_export.sh`; docs/57 §4.3) |
| Zone mix Copy/Export | `ZONE_MIX_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | F1 **Zone mix** **Copy** / **Export TSV** actions: focusable ring pair with Enter/Space/A/click activation, Left/Right switching, Ctrl+C copy, Up back to the last row, and unchanged row read-only navigation/cancel; full modeled city + ascending-id settlement rows independent of selected scope/UI/payload order, localized headers and explicit `—` reasons for zero/missing/unavailable fields, TSV quoting/trailing newline, atomic `user://exports/zone_mix.tsv` overwrite with 1,024-row/1 MiB bounds and closed/empty/unavailable/IO-failure refusals, headless clipboard fallback, bounded ≤160 polite live status, EN/DE/pseudo a11y ≤120/240, photo hide/refusal, and unchanged panel/world/bridge checksums and save bytes (`scripts/smoke_zone_mix_export.sh`; docs/57 §5.12) |
| Controls help | `CONTROLS_HELP checks=19 rows=44` | Full keyboard reference (movement, build tools including `Ctrl+B` build catalog and `Ctrl+F` locate building search, simulation rows including `Ctrl+E` events, `Ctrl+R` research tree and `Ctrl+T` table, overlays, `Home` dashboard sections index, live rebindable time keys, settlements, camera presets, bus line tool, `Ctrl+M` bus stop markers, and `Ctrl+H` stalled chip, and `Shift+V` land-value overlay), a live Gamepad column that follows `[pad_actions]` and `[actions]`, and focus trap |
| Time control rebinding | `TIME_REBIND status=ok checks=91 default=1 capture=1 conflict=1 pause=1 speed1=1 speed2=1 speed4=1 persist=1 reset=1 export=1 controls=1 pad=1 i18n=1` | Four rebindable `time_pause`/`time_1x`/`time_2x`/`time_4x` actions (defaults Space/1/2/4) with conflict-free defaults, per-action capture, conflict/movement/reserved refusal naming the action, live world keys pausing/resuming/setting 1×/2×/4× under text-entry, modal/photo, lot-mode, campaign, and server read-only/admin routing, per-profile `[actions]` persistence, Reset, keybind profile Export/Import round-trip, controls overlay/help rows, preserved pad hints/focus, focus-loss auto-pause semantics, and EN/DE bounded copy (`scripts/smoke_time_rebind.sh`) |
| Selected-building details | `BUILDING_DETAIL status=ok checks=32 phases=1 crew=1 materials=1 occupancy=1 missing=1 pad=1 focus=1`; `BUILDING_SERVICES status=ok checks=40 water=1 power=1 waste=1 school=1 clinic=1 police=1 fire=1 missing=1 readonly=1 pad=1 i18n=1`; `BUILDING_DETAIL_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | Read-only building card with bounded ≤120-character row names, localized EN/DE service rows and reasons, Reduced-motion instant reopen, and pad/Esc/B close returning focus to the building selection; seven per-network connection rows report Connected/Not covered/`—` with source name/count or reason without mutating checksums. Focusable **Copy** / **Export TSV** actions (Left/Right ring with Close/repair/upgrade/context, Enter/Space/A/click, Ctrl+C while the card owns focus) export the full modeled detail as deterministic localized TSV (`Section, Field, Value, Unit/Status, Reason, Missing`) in fixed Building/Construction/Occupancy/Services/Operations/City context/Repair/Upgrade order independent of focus/confirm state/payload key order; absent/invalid/non-finite/negative/wrong-type fields show `—` with an explicit Missing reason and never invented rows, TSV quoting escapes tabs/newlines/CR/quotes with LF trailing newline, headless clipboard records the exact text and reports unavailable, atomic `.tmp` overwrite writes `user://exports/building_detail.tsv` with 1,024-row/1 MiB bounds, and closed/hidden/photo/empty/unavailable refusals leave stores, saves, checksums, camera, selection, and repair/upgrade state untouched (`scripts/smoke_building_detail_export.sh`) |
| Build catalog palette | `BUILD_CATALOG status=ok checks=<n> open=1 rows=20 select=1 locked=1 cost=1 close=1 pad=1 readonly=1 i18n=1`; `BUILD_CATALOG_FILTER status=ok checks=<n> all=1 category=1 search=1 de=1 empty=1 clear=1 select=1 readonly=1 pad=1 i18n=1`; `CATALOG_SORT status=ok checks=<n> default=1 name=1 cost=1 age=1 ties=1 combo=1 empty=1 focus=1 pad=1 select=1 i18n=1 readonly=1`; `BUILD_CATALOG_EXPORT status=ok checks=<n> copy=1 export=1 full=1 filter=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | `Ctrl+B` (or the focusable HUD **Catalog** button) opens a modal list of all 20 starter blueprints grouped by category, with localized name, category, age, availability/lock, and locale-formatted cost; the active row is marked `Selected ·` and focused. A filter bar adds category chips with counts (All plus actual categories), a trimmed case-insensitive search over localized EN/DE names, blueprint id, category, and age, a filtered `Showing X of Y` count, a localized no-match empty state with **Clear filters**, and resets to All/empty on each open; deterministic Default/Name/Cost/Age sort modes apply after filtering while preserving the selected marker, filtered-result/sort changes announce politely through the bounded live region, and search-focused text keys never trigger world hotkeys. Tab/Left-Right and the D-pad cycle filter controls, rows, and Close while Up/Down/Home/End/Enter/A row behavior is unchanged; the active row remains marked across a filter refresh. Focusable **Copy** and **Export TSV** actions appear beside Close only while the modal is open with modeled entries: Left/Right from Close enters the action pair (Copy/Export/Close ring), Enter/Space/A/click activates, Ctrl+C copies while the modal owns focus, typed search-field text never triggers actions, and the preserved filter/search/sort/rows/Close Tab ring is unchanged. Export is the full modeled catalog in unique ascending-id order, independent of active category/search/sort/selection/UI cap/payload order, with a localized summary line, 14 localized columns (ID, Name, Category, Age, Status, Lock / unlock reason, Cost, Footprint, Stories, Structure, Resident capacity, Job slots, Description, Missing), `—` plus explicit localized Missing reasons for absent/wrong-type/non-finite/negative fields, standard TSV quoting with LF and a trailing newline, and writes atomically via `.tmp` + rename to `user://exports/build_catalog.tsv` (injectable directory, 1,024-row/1 MiB caps, deterministic overwrite, directory targets, write-failure cleanup). Headless clipboard records the exact TSV and reports unavailable honestly; closed/hidden/empty/unavailable/photo states refuse with localized status/live messages; status is bounded ≤160 and polite live announcements ≤120; EN/DE keys, labels/columns differ with names ≤120 and descriptions ≤240 under pseudo expansion; copy/export never select a starter or change selection, stores, checksums, or saves. Up/Down or the D-pad moves the gold ring, Home/End jump, Enter/A selects an available row through the existing starter path, locked rows refuse locally, and Esc/B closes without pausing and returns focus to the build strip. Photo mode hides it and refuses `Ctrl+B`; empty/failed states show localized reasons; EN/DE labels differ, Reduced motion reveals instantly, and no store checksum or save changes. At 150/200% UI scale the modal stays bounded to the viewport with a scrolling body and a pinned, reachable hint/Copy/Export/Close footer, draws above the HUD chips and time cluster, and keeps its authored 100% height (`scripts/smoke_build_catalog.sh`, `scripts/smoke_catalog_sort.sh`, `scripts/smoke_build_catalog_export.sh`) |
| Locate building search | `LOCATE_BUILDING status=ok checks=<n> open=1 search=1 filter=1 order=1 jump=1 empty=1 pad=1 readonly=1 i18n=1`; `LOCATE_BUILDING_SMOKE OK` | `Ctrl+F` (or the focusable HUD **Locate** button) opens a read-only modal of placed buildings from `world_placements()` plus district/settlement names: unique placement ids sorted ascending, capped at 32 with an overflow count, each row showing localized starter name, `#id`, localized kind, blueprint id, district/settlement or honest none labels, and rotation. The LineEdit searches name, blueprint id, kind, district, settlement, and id case-insensitively in EN/DE; duplicate names stay separate rows by id. Up/Down wrap rows, PageUp/PageDown step eight, Home/End jump, Enter/A/Space/click jumps the camera to that placement anchor through the shared fly-to (instant under Reduced motion), closes the modal, and returns focus to the build strip without selecting or mutating the city; Esc/B close without pausing; search-focused text letters never trigger world hotkeys; photo mode hides/closes and refuses opening; empty city, closed store, missing store, and no-match states show localized reasons; EN/DE labels differ, all a11y names/descriptions stay ≤120 characters under pseudo expansion, and store checksums/save bytes are unchanged (`scripts/smoke_locate_building.sh`; docs/100 B-137) |
| Selected-citizen details | `CITIZEN_DETAIL status=ok checks=<n> hidden=1 select=1 fields=1 missing=1 close=1 pad=1 readonly=1 i18n=1`; `CITIZEN_ASSIGN status=ok checks=<n> job=1 commute=1 unassigned=1 pad=1 i18n=1`; `CITIZEN_FOCUS status=ok checks=<n> home=1 work=1 missing=1 refuse=1 readonly=1 pad=1 i18n=1`; `CITIZEN_DETAIL_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | Read-only F2 citizen card with focusable **Focus home** / **Focus workplace** and **Copy** / **Export TSV** actions: Tab/D-pad from Close reaches them, Enter/Space/A/click eases the Mayor camera to the real placement centre, Reduced motion snaps, the card stays open and live, missing ids disable with a localized reason, stale disappearance refuses and refreshes disabled, EN/DE copy, ≤200 a11y names/descriptions, ≤120 polite live region, and unchanged world/construction/population/named/economy checksums (`scripts/smoke_citizen_detail.sh`). Copy/Export are visible/enabled only while the card is open with a modeled resident, join the card ring with Focus actions/Close, Left/Right switch the pair, Ctrl+C copies while the card owns focus, and export the full fixed 20-row resident model in deterministic localized 6-column TSV with summary/missing headers, `—` + explicit missing reasons, standard quoting, trailing newline, headless clipboard fallback, atomic `user://exports/citizen_detail.tsv` with 1,024-row/1 MiB bounds, closed/hidden/empty/unavailable/directory/IO refusals, photo hide/refusal, bounded EN/DE/pseudo a11y copy, and unchanged camera/stores/save/checksums (`scripts/smoke_citizen_detail_export.sh`). |
| Camera view presets | `CAMERA_PRESETS status=ok checks=94 save=1 recall=1 empty=1 persist=1 pad=1 instant=1`; `CAMERA_PRESETS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | Four saved views per slot, disk round-trip, empty no-op, ~250 ms ease, Reduced-motion snap, and pad recall with focus outside the camera; the pause-menu Copy/Export pair exports every modeled view in slot/view order, quotes TSV, writes atomically under the caps, keeps EN/DE a11y bounded, and leaves presets, settings bytes, camera, and save untouched (`scripts/smoke_camera_presets_export.sh`) |
| Camera pointer settings | `CAMERA_SETTINGS status=ok checks=99 edge=1 zoom=1 deadzone=1 persist=1 menu=1 i18n=1`; `SETTINGS_ROWS status=ok checks=99 rows=1 live=1 persist=1 cancel=1 reset=1 pad=1 i18n=1 pause=1` | Defaults off, edge scroll toward both tested edges with a capped step and a dead zone, modal/text/drag blocking, zoom-to-cursor ground point fixed within 5 cm plus the 10 m/420 m clamp, `[gameplay]` round-trip and preservation by an unrelated save, both main-menu rows with a bounded a11y pair and the focus ring, main-menu Save persistence plus Cancel/Reset restore, both pause-menu rows reachable by D-pad/keyboard with live apply and immediate persistence, EN/DE labels |
| Time controls | `TIME_CONTROLS status=ok checks=48 pause=1 rate=1 focus=1 edit=1 frozen=1 server=1 vote=1`; `TIME_REBIND status=ok checks=91 default=1 capture=1 conflict=1 pause=1 speed1=1 speed2=1 speed4=1 persist=1 reset=1 export=1 controls=1 pad=1 i18n=1` | Clock is a status label (not a live region, so it does not spam every tick); the pause banner and authority hint are polite live regions; rate changes announce `Simulation speed N×`; the pause reason is stated; a non-admin server cluster is read-only with the vote affordance only when allowed; default Space/1/2/4 (or rebound `time_pause`/`time_1x`/`time_2x`/`time_4x` keys) and pad Back/A/D-pad reach every control |
| HUD Light/Dark theme | `HUD_LIGHT status=ok checks=362 hud=1 chips=1 time=1 minimap=1 toast=1 switch=1 hc=1 layout=1 contrast=1 readonly=1` | The CanvasLayer HUD re-resolves its chrome from the active theme mode on the next HUD refresh: stats panel, seven chips and their actions, HUD buttons, toast/status/modal/save tones, road-width row, time cluster, F1 dashboard shell and sections index, and minimap frame/controls/legend all switch Dark→Light→High contrast with every surface required to differ, keep identical layout rects and the #1269 column bound plus #1272 chip/time clearance, clear AA in every theme mode, restore the opening colours on Dark, and leave stores, checksums, and save bytes unchanged (`scripts/smoke_hud_light.sh`) |
| Hand-styled UI surfaces Light/Dark | `LIGHT_MODE status=ok checks=<n> menu=1 settings=1 catalog=1 district=1 placement=1 campaign=1 panels=1 pause=1 controls=1 mods=1 light_start=1 switch=1 hc=1 contrast=1 restore=1` | The main menu and its Settings overlay, the Build catalog modal, the District overview, the bottom-left Placement preview, the "First Settlement" campaign header, the five F1 dashboard sub-panels, the pause menu, the controls reference, and the mod manager record their semantic colour roles and re-resolve them when the root theme changes: every fixed surface switches Dark→Light and Dark→High contrast, every text pair clears WCAG AA in all three modes, a pause menu opened while Light is already active resolves both its panel and title (the captured-constant regression that paired the light panel with dark text at 1.05:1), and switching back restores the opening colours without touching stores, checksums, or save bytes (`scripts/smoke_light_mode.sh`) |
| Theme matrix (F1 dashboard panels) | `THEME_MATRIX status=ok modes=3 surfaces=30 checks=212 contrast=1` | Builds every key surface once in Dark, then walks Dark / Light / High contrast through the Settings Theme row path: main menu, Settings, HUD, F1 dashboard shell, all sixteen F1 dashboard sub-panels (sections index, demand, budget breakdown, happiness breakdown, production, zone mix, zone growth, district budgets, events summary, construction queue, service staffing, age roadmap, season, loans, maintenance, advisor), build catalog, district overview, pause menu, controls help, mod manager, save picker, the Wave 106 read-only content browser, and the multiplayer recipe / road-width / building-move debug panels. Each surface's fill and primary text must resolve to the active palette (a pure build-time Dark capture is accepted only as a printed `THEME_MATRIX_CAPTURED` follow-up, never silently counted), the three modes must differ, and every pair must clear WCAG AA (`scripts/smoke_theme_matrix.sh`, two identical isolated runs) |
| Time-vote developer panel Copy/Export | `TIME_VOTE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | Focusable **Copy status** / **Export TSV** pair on the read-only multiplayer time-vote panel: the existing Copy keeps its deterministic 12-row status summary, and Export writes the FULL modeled vote as localized TSV (`Section`, `Field`, `Value`, `Missing`) in fixed field order (vote id/kind/proposal/state/status/initiator/checksum, yes/no/abstain/voters/online/required majority, ticks/remaining/cooldown, paused/clock, permissions, error) with `—` + explicit Missing reasons for unmodeled fields (abstain is not on the wire; voters and majority derive only from modeled counts), TSV quoting for tabs/newlines/CR/quotes/backslashes, atomic `user://exports/time_vote.tsv` (injectable directory/bounds, 1,024-row/1 MiB caps), headless clipboard recording, click/Enter/Space/A/pad activation with Left/Right pair switching, bounded polite status/live and a11y names/descriptions, Reduced-motion instant status, and no vote command, model, store, save, or checksum mutation (`scripts/smoke_time_vote_export.sh`; two identical isolated runs) |
| Day/night cycle | `DAY_NIGHT status=ok checks=15 noon=1 dusk=1 night=1 floor=1 off=1 frozen=1 persist=1`, `PHOTO_TIME status=ok checks=11 day=1 night=1 readonly=1 restore=1 capture=1 i18n=1 pad=1` | Noon/dusk/midnight elevation, energy, warm/cool colour ordering, and the procedural dawn/day/dusk/night sky gradient with readable ambient floor; Off pins noon at every clock point; a frozen clock leaves the light unchanged and resumes on the next simulated second; `[gameplay] day_night` round-trip; photo-mode time scrub stages only presentation and restores On/Off cleanly; 20,000 applies measured at under 100 µs each, one light, no extra draw call |
| Weather effects | `WEATHER status=ok checks=55 clear=1 rain=1 snow=1 clamp=1 toggle=1 deterministic=1 readonly=1 i18n=1`; `WEATHER_WIND status=ok checks=14 deterministic=1 bounded=1 neutral=1 rain=1 snow=1 day=1 season=1 seed=1 freeze=1 readonly=1 max_speed=5.0` | Clear draws nothing; rain and snow emit and are visible; intensity clamps and unknown tokens clear; the visuals toggle hides and restores; the deterministic day/seed forecast matches `forecast_for` and is independent of wall-clock time; the zoom gate and camera follow work; freeze holds the weather in place; the deterministic horizontal wind is bounded, changes with day/season/seed, stays neutral when clear, slants rain streaks and drifts snow in the real emitters, and preserves the applied wind under freeze; the core world checksum is unchanged; EN/DE labels; `[gameplay] weather_visuals` round-trip |
| Environment settings rows | `ENV_SETTINGS_ROWS status=ok checks=33 daynight=1 weather=1 sim=1 live=1 persist=1 cancel=1 reset=1 pad=1 i18n=1` | Day/night cycle, Weather visuals, and Weather affects simulation rows in the shared Settings panel: defaults On/On/On, sanitize fallback, live preview through the real day/night, weather, and weather-sim paths, Cancel restore without writing, Save persisting alongside camera/toast rows, pause-menu audio save preserving them, reload reflection, Reset defaults live and saved, EN/DE labels and bounded a11y descriptions, and the keyboard/pad focus chain (`scripts/smoke_env_settings.sh`) |
| Editor | `BLUEPRINT_EDITOR_A11Y checks=144 labelled=24` | 15 core controls, nine palette chips, grid readout, first-run card, 160-character bounds |
| Editor objective card | `OBJECTIVE_CARD status=ok checks=39 rows=3 dismiss=1 reopen=1 persist=1 complete=1 reset=1 first=1` | Dismiss and Minimise are focusable; completed-row names update to “Done”; progress stays a polite live region; descriptions stay ≤160 chars |
| Save slot picker | `THUMB_REPAIR status=ok checks=41 slots=3 repaired=2 skipped=1 corrupt=1 stable=1`; `SAVE_SLOTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 search=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`; `SAVE_PACK_BADGE status=ok checks=67 base=1 live=1 version=1 checksum=1 omit=1 refresh=1 invalid=1 copy=1 repair=1 restore=1 picker=1 missing=1 export=1 i18n=1 pseudo=1 a11y=1 readonly=1` | Focusable **Repair previews** action: missing images generated, corrupt images preserved as `.corrupt` and regenerated, valid bytes untouched, saves unchanged. Pickers show the localized content-pack badge from the display sidecar (`Pack <id> <version>` / `Pack <id>` / `Paket ...`) or `—` when absent and never load the save to obtain it. Focusable **Copy** / **Export TSV** actions in the picker footer export all three modeled save-slot rows in fixed slot order independent of search/sort/selection as escaped localized TSV (18 columns: Slot, ID, State, Name, City, Population, Day, Age, Tier, Buildings, Placements, Size, Readable, Corrupt, Thumbnail, Metadata, Pack, Missing) with `—` plus explicit localized reasons for absent/corrupt fields (including `pack unavailable` / `Paket nicht verfügbar`), headless clipboard recording, Ctrl+C routing, bounded polite status/a11y text, closed/hidden/empty/unavailable/oversize/IO refusals, 1,024-row/1 MiB caps, and atomic `user://exports/save_slots.tsv` writes that never touch saves or sidecars (`scripts/smoke_save_slots_export.sh`, `scripts/smoke_save_pack_badge.sh`) |
| Library browser | `BLUEPRINT_BROWSER checks=107` | List, filter, sort, copy, preview and no-preview states |
| Pause menu | `PAUSE_MENU checks=70 a11y=1 focus=1 pad=1` | Resume focus on open, polite open announcement, forward/reverse Tab ring, closed D-pad cycle, labelled panel/rows, EN/DE parity, save slot, restart confirmation, live autosave cadence, and edge-scroll/zoom-to-cursor rows |
| Pause controls reference | `CONTROLS_OVERLAY status=ok checks=192 actions=93 rebind=1 groups=6 pad=1 scroll=1 focus=1`; `CONTROLS_FILTER status=ok checks=273 label=1 id=1 key=1 group=1 empty=1 clear=1 focus=1 pad=1 i18n=1`; `CONTROLS_COPY_EXPORT status=ok checks=<n> copy=1 export=1 filter=1 empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1` | Every rebindable row (including the four time actions) is generated from the live binding model, fixed world/photo rows resolve from the conflict catalog, simulated Build and Time rebinds change the displayed keys, Camera/Build/Time/UI/World/Photo grouping, pad labels only with a pad and time hints preserved, scroll clamps at both ends, Esc/B returns focus to the Controls row, pause state unchanged, closed panel consumes no input, Reduced-motion instant open, EN/DE a11y bounds; the focusable live filter matches trimmed case-insensitive label/id/key/pad/group, keeps ordered rows across all six groups, shows a localized count and no-match state, clears/reopens to the full 93-row list, preserves focus/Tab/D-pad/A/scroll behavior, and leaves bindings/InputMap/settings/pause untouched; focusable Copy/Export (and Ctrl+C) act on the visible filtered rows as localized TSV with summary/header/counts, atomic deterministic `controls_reference.tsv` under `user://exports/`, explicit empty/no-match/oversize/failure refusals, headless clipboard fallback, bounded live announcements, keyboard/pad focus ring, EN/DE/pseudo and RTL bounds, and no save/config mutation |
| Sound cues | `SOUND_CUES status=ok checks=<n> synth=1 ui=1 place=1 error=1 completion=1 mute=1 off=1 persist=1 pause=1 readonly=1 pad=1 i18n=1` | Synthesis determinism/bounds, cue mapping and real UI/world edge triggers, one cue per completion batch, Master mute/volume-0/Off zero-stream gating, On/Off default and persistence/profile isolation, pause/photo/frozen suppression, unchanged world save/checksums, keyboard/pad Settings rows, Reduced-motion instant open, and EN/DE/pseudo bounded copy (`scripts/smoke_sound_cues.sh`) |
| Sound cue volume | `SOUND_CUE_VOLUME status=ok checks=<n> default=1 clamp=1 persist=1 isolate=1 apply=1 zero=1 off=1 ui=1 pad=1 i18n=1` | Default 80, clamp/sanitize invalid values, legacy default, per-profile persistence/save/reload/reset/Cancel, profile isolation, live player gain applied without changing synth hash/PCM bytes, zero-volume accepted at -80 dB amplitude, Off/Master mute/Master volume-0 gating unchanged, main-menu and pause sliders with keyboard/pad steps, and EN/DE bounded a11y labels (`scripts/smoke_sound_cues.sh`) |
| Notification history | `TOAST_CENTER status=ok checks=67 history=1 dedupe=1 clear=1 focus=1 pad=1 instant=1 reset=1` | Real toast calls recorded with severity and simulated stamp, same-second dedupe with count, 50-entry cap, Clear all, scrollable focus-trapped list, Esc/B returns to the invoking row, instant Reduced-motion open, load/New City reset |
| Notification camera focus | `TOAST_FOCUS status=ok checks=63 target=1 noTarget=1 camera=1 pad=1 restore=1 persist=1 instant=1` | Anchored row eases the camera onto its recorded cell, read-only row is a no-op, D-pad/A activation, gameplay focus restored, serialized/restored payload focuses the same cell with bounded size, Reduced-motion snap |
| Notification filters | `NOTIFICATION_FILTER status=ok checks=<n> category=1 severity=1 empty=1 pad=1 focus=1 i18n=1` + `NOTIFICATION_FILTER_SMOKE OK` | Additive category storage/restore, category and severity cycling over All + authoritative choices, combined filtering in chronological order, distinct no-match empty state, focus/pad/keyboard ring, EN/DE + ≤120 pseudo a11y, unchanged history and world checksums |
| Notification sort | `NOTIFICATION_SORT status=ok checks=<n> time=1 oldest=1 severity=1 category=1 name=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1` + `NOTIFICATION_SORT_SMOKE OK` | Focusable **Sort** control cycles Newest (default arrival preservation), Oldest, Severity, Category, and Name over filtered+searched rows; deterministic day/time/seq/arrival tie-breakers keep equal keys stable; displayed rows and Copy/Export TSV share the same order while preserving the existing summary/filter header and atomic bounds/escaping contract; closed focus ring, D-pad/keyboard/A/click, session persistence, EN/DE + ≤120 pseudo a11y, and no history/world/save/profile mutation (`scripts/smoke_notification_sort.sh`, two identical isolated runs) |
| Notification copy/export | `NOTIFICATIONS_EXPORT status=ok checks=<n> copy=1 export=1 filter=1 search=1 empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1` + `NOTIFICATIONS_EXPORT_SMOKE status=ok` | Focusable **Copy** and **Export TSV** actions (plus Ctrl+C) operate on the currently visible (category + severity + search filtered) rows as escaped localized TSV with a deterministic summary and category/severity/search header and columns Day, Time, Category, Severity, Anchor, Message, Count, Seq, Ack key; Export writes atomic deterministic `notifications.tsv` under `user://exports/` (injectable directory for smoke) with 1,024-row/1 MiB bounds, overwrite safety, and explicit empty/no-match/oversize/IO-failure statuses; headless clipboard fallback, bounded polite status announcements, closed-ring keyboard/pad focus, typed-key search isolation, Esc/B close, Reduced motion, RTL geometry, EN/DE/pseudo bounds, and no history/world/save/profile mutation |
| Notification actions | `NOTIFICATION_ACTIONS status=ok checks=<n> anchor=1 activate=1 disabled=1 stale=1 pad=1 reduced=1 readonly=1 i18n=1` + `NOTIFICATION_ACTIONS_SMOKE OK` | Anchored rows act from Enter/Space/A/click and close panel+overlay through `resume()`, restore gameplay focus, and ease to the recorded anchor (snap under Reduced motion); rows without a usable anchor stay visible/muted/non-actionable with a localized reason; stale/replaced/out-of-range/missing-or-refused-callback rows stay open and paused without moving the camera; Clear all, Close, Esc/B, D-pad, EN/DE and ≤120-char pseudo a11y hold; no world store checksum, charge, edit, or save write changes |
| Notification unread | `NOTIFICATION_UNREAD status=ok checks=<n> unread=1 badge=1 ack=1 clear=1 pad=1 i18n=1` + `NOTIFICATION_UNREAD_SMOKE OK` | Toasts increment unread while closed (same-second dedupe does not double-count), the Notifications entry badge/a11y name and description carry the count and hide in photo mode, opening acknowledges current rows and clears unread, Clear all/New City/restart re-arm, filters/row/focus ring/Esc/B/pad behavior hold, and EN/DE plus ≤120-character pseudo copy differ with no raw keys |
| Notification acknowledgements | `NOTIFICATION_ACK status=ok checks=<n> persist=1 reload=1 isolate=1 corrupt=1 cap=1 readonly=1` | Stable additive `seq`/`ack_key` history identity round-trips through payload/restore; `notifications.cfg` is a dedicated atomic bounded v1 per-profile file that survives fresh store/world reload, isolates named profiles without touching legacy/default files, fails cleanly for missing/corrupt/oversized/unknown/wrong-typed files, enforces the 128-key cap and oldest-drop bound, and leaves every world store checksum and save signature unchanged |
| Toast announcements | `TOAST_A11Y status=ok checks=97 polite=1 assertive=1 queue=1 dedupe=1 hidden=1 toggle=1 bench=1` | Severity mapping (polite info, assertive error), ordered queue without drops or interruption, 2 s dedupe while history still counts, hidden non-interactive live region, Off/Polite/Assertive persistence, no re-announce on Notifications open, unchanged render checksum |
| Toast verbosity | `A11Y_VERBOSITY status=ok checks=41 minimal=1 normal=1 verbose=1 persist=1 off=1 pad=1 i18n=1` | Minimal drops warnings and routine lines while keeping errors and focus-critical toasts; Normal keeps the shipped chatter and drops routine; Verbose admits routine confirmations; `filtered_count` proves each drop; Off wins over Verbose and counts nothing; `[accessibility] toast_verbosity` save/load round-trip and Normal default; three-choice reachable Settings row with a live preview; EN/DE labels and the pseudo-locale length budget |
| Overlay data table | `DATA_TABLE status=ok checks=<n> empty=1 rows=1 nav=1 copy=1 pad=1 i18n=1 bench=1`; `DATA_TABLE_EXPORT status=ok checks=<n> copy=1 export=1 header=1 escape=1 empty=1 pad=1 i18n=1`; `DATA_TABLE_FILTER status=ok checks=<n> match=1 nav=1 nomatch=1 empty=1 clear=1 copy=1 export=1 typed=1 pad=1 focus=1 i18n=1 bounds=1 readonly=1`; `DATA_TABLE_SORT status=ok checks=<n> column=1 asc=1 desc=1 filter=1 export=1 tie=1 focus=1 pad=1 i18n=1 readonly=1` | `Ctrl+T` opens a read-only modal table for the active overlay (service coverage sites with radius/served counts and summary, city housing/jobs/utilities plus waste/health/fire when open, traffic graph edges, painted zones). Arrows/D-pad move rows and columns; each cell name/announcement carries its row label, column header, and value through a zero-alpha polite live region; Tab reaches Filter/Clear filter/Sort/Copy, Export TSV, and Close; headless Copy records the TSV and reports an unavailable clipboard status without a clipboard write; Export writes an atomic deterministic `user://exports/data_table_<overlay>.tsv` (injectable directory for smoke) with quoted TSV escaping, visible header, LF/trailing newline, 1,024-row/1 MiB bounds, empty/unavailable/oversize refusal without clobbering existing files, overwrite safety, and polite bounded status; the focusable Sort button cycles Default → each visible column ascending/descending (numeric-aware plain numerals/percent vs case-insensitive lexicographic, numeric before text, original row index ascending tie-break in both directions), applies after the 64-char filter and before grid/a11y/focus/Copy/Export bounds, disables cleanly on empty/unavailable data, resets on Open, preserves filter-field typed/caret key ownership and RTL/focus styles, and announces politely through the bounded live region; Esc/B closes only the modal, leaves the overlay intact, and no store or render checksum changes; EN/DE labels/headers/status and a 150% scale fit hold |
| District policy rates | `DISTRICT_POLICY_UI status=ok checks=<n> res=1 com=1 ind=1 clamp=1 cancel=1 confirm=1 persist=1 projection=1 pad=1 i18n=1` | The F1 dashboard row and `Shift+D` open a focused modal for the containing district policy's residential/commercial/industrial zone tax rates and service funding percentage (bounds `50–150%`). Keyboard Left/Right and pad D-pad step a focused row by 5 with an old → new pending display, a visible clamp reason at the bounds, and live read-only bridge projections; Tab/Up/Down or D-pad walk the four rows plus Confirm and Cancel. Esc/B cancels and returns focus to the dashboard row; photo mode hides and closes the editor; Reduced motion reveals it instantly; explicit Confirm writes only changed fields through the dedicated bridge setters and neutral/unchanged confirms leave save bytes identical; confirmed values survive save/load. EN/DE labels differ, never leak keys, and every a11y name/description is bounded at 120 chars after pseudo expansion (`scripts/smoke_district_policy_ui.sh`) |
| Read-only minimap | `MINIMAP status=ok checks=<n> roads=1 placements=1 camera=1 toggle=1 readonly=1 i18n=1`; `MINIMAP_VIEW status=ok checks=<n> zoom=1 clamp=1 pan=1 reset=1 layers=1 pad=1`; `MINIMAP_RECENTRE status=ok checks=<n> click=1 clamp=1 outside=0 readonly=1 pad=1 i18n=1`; `MINIMAP_ZOOM status=ok checks=<n> in=1 out=1 reset=1 clamp=1 layer=1 pan=1 focus=1 pad=1 rtl=1 photo=1 readonly=1 i18n=1`; `MINIMAP_LAYERS status=ok checks=<n> base=1 services=1 traffic=1 zones=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1`; `MINIMAP_DISTRICTS status=ok checks=<n> districts=1 settlements=1 legend=1 cycle=1 empty=1 pad=1 readonly=1 i18n=1`; `MINIMAP_TRANSIT status=ok checks=<n> lines=<n> cycle=1 empty=1 color=1 coordinates=1 pad=1 readonly=1 i18n=1`; `MINIMAP_COLOR_MODE status=ok checks=<n> modes=5 off=1 live=1 layers=7 invariants=1 photo=1 readonly=1 i18n=1`; `MINIMAP_CONSTRUCTION status=ok checks=<n> sites=1 completed=1 order=1 skip=1 cap=1 legend=1 hide=1 pad=1 photo=1 reduced=1 readonly=1 i18n=1`; `MINIMAP_EVENTS status=ok checks=<n> active=1 upcoming=1 order=1 skip=1 cap=1 legend=1 hide=1 pad=1 photo=1 reduced=1 readonly=1 i18n=1`; `MINIMAP_EXPORT status=ok checks=<n> copy=1 export=1 full=1 layers=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`; `MINIMAP_LEGEND_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | Read-only `M` panel samples `roads()` and the bounded compact `world_placements_compact(4096)` projection on a 0.5 s static refresh with bounded reads and adds session-only Base/Services/Traffic/Zones/Districts/Transit/Events layers cycled by the focusable on-panel **Layer** button, `L` while focused, or pad `X` while focused (no global chord; Esc/B/M/zoom/pan/recentre unchanged). Base adds active construction-site markers joined from `construction_sites()` + cached `world_placements_compact()` geometry by placement id: completed sites excluded, malformed/missing-geometry rows counted as skipped, ascending placement-id order capped at 256 with `+N more`, exact placement footprint/centre projection, distinct magenta outlined+pip marker (palette-aware across five modes, Off exact), Base hit-test helper, legend entry, count summary, Base hint, and named empty state (`no construction sites`) with localized EN/DE labels; non-Base layers hide them and do not read construction data. Services draws operational utility/civic site radii and home coverage tint, Traffic colours loaded edges by the live congestion ratio with overload/peak hint, Zones paints zone_state cells including park, Districts draws named policy circles with colour-coded fills/outlines plus tinted settlement boundary rings with district/settlement counts, and Transit draws committed bus line ribbons and distinct stop markers from `transit_lines()`/`transit_state()` in `bus_lines.gd`'s deterministic per-line palette with line/stop/rider legend counts; Events draws active/upcoming city-event markers from cached `events_state()` rows (x/z or cell coordinates through the shared projection), active rows first by soonest end then upcoming by soonest start with deterministic id/cell tie-break, invalid/non-finite/out-of-range/missing-day rows counted skipped, capped at 256 with `+N more`, warm filled-circle active vs cool hollow-diamond upcoming markers (palette-aware five modes, Off exact), Active event/Upcoming event legend entries, `Events: {active} active · {upcoming} upcoming` summary, Events hint, and named empty state `No active or upcoming events`; non-Events layers hide/clear markers and do not read event data. Layer-level missing/empty stores read `—` with a localized reason. Layer reads are lazy per active layer and bounded (512 roads / 4,096 placements / 256 construction sites / 256 service sites / 512 traffic edges / 4,096 zone cells / 64 district policies / 64 settlements / 64 transit lines / 512 transit stops / 512 transit segments / 256 event markers; overflow noted) and the selection survives hide/show without saving. Focusable **Zoom +** (`+`), **Zoom −** (`−`), and **Reset** (`↺`) buttons in the header control row outside the map square join the panel and **Layer** button in one local focus ring: `Tab`/`Shift+Tab` and button-focused `Up`/`Down` wrap; `Left`/`Right`/`Enter`/`Space`/`A` activate the focused control via the clamped `zoom_by`/`reset_view` methods; panel-focused arrows/`Enter`/`L`/`Home` remain unchanged. Keyboard `+`/`=`, `-`, `Home`/`0` zoom/reset while the minimap owns focus and are consumed before world hotkeys, while unfocused/closed/hidden states reject them. Wheel/LT/RT zoom 0.5x–4x, middle-drag/arrows pan, `Home` resets, and the view clamps inside the fitted city rect; Zoom + at max, Zoom − at min, and Reset at the default view refuse politely with dimmed state, localized tooltip/description, and a bounded live announcement without dropping focus. Pad `A` activates the focused control (or recentres on the focused panel), `X` cycles the layer, focused D-pad walks/activates or pans, and LT/RT keep their one-step press edge. A left click inside the map square maps through the inverse world→panel transform, clamps to the fitted bounds, recentres the Mayor camera, and is consumed so it never places a building or changes a placement/construction/population/service/utility/zone/economy/policy/settlement/transit/save checksum; outside clicks and closed clicks pass through. `Enter` or pad `A` on the focused panel recentres to the map centre; click or `Tab` focuses the panel/button and pad `LT`/`RT` zoom while open; photo mode hides and restores the panel. EN/DE labels, legends, live announcement, and a11y copy stay within the 120-character pseudo-locale bound; camera snap/redraw have no Tween (Reduced motion adds no branch). The minimap palette follows the live color mode across all seven layers (roads/context, home/work/civic kinds, construction markers, service sites and home states, zone fills, district/settlement fills and outlines, camera/cone/focus, traffic ramp/overload, transit casing/stops and bus line colors, active/upcoming event markers); Off keeps the exact shipped literals/alphas, live switches recolor cached geometry without source reads or save/checksum changes, and photo/hide-restore retains layer and mode. Focusable **Copy** and **Export TSV** actions in a row below the view controls (panel → Layer → Zoom + → Zoom − → Reset → Copy → Export ring; Left/Right switch Copy/Export; Enter/Space/A/click activate; Ctrl+C while minimap-focused copies and is consumed before world hotkeys) are visible/enabled only with a modeled non-empty active-layer legend; Copy records the full deterministic localized TSV and uses the clipboard seam when available (headless reports unavailable); Export atomically writes `.tmp`+rename to `user://exports/minimap.tsv` with 1,024-row/1 MiB caps, deterministic overwrite, directory/write-failure refusal preserving the final file, and closed/hidden/photo/empty/unavailable refusals with bounded status/live messages. Export is independent of focus, selection, and payload key order and fixes the schema: localized `#` summary lines plus 8-column TSV (Layer, Section, Field, Value, Unit, Status, Reason, Missing) with LF/trailing newline/standard TSV quoting, ordered Map/Camera/View/Status/Counts/Legend rows for the active layer, `—` + localized Missing reasons for absent/wrong-type/non-finite/invalid fields, and no camera/layer/zoom/pan/selection/store/save/checksum mutation; all new copy stays under `base.ui.minimap.*` in EN/DE within the 120/240/160/120 bounds (`MINIMAP_EXPORT`, `scripts/smoke_minimap_export.sh`); a second focusable **Copy**/**Export TSV** pair (Key Copy → Key Export in the same ring, Left/Right within the pair) exports the legend key itself from `minimap_legend.gd`'s deterministic model: every modeled symbol row independent of the two-row display cap, width, focus, or selection, with a localized summary and 10 columns (`Layer`, `Symbol`, `Label`, `Kind`, `Colors`, `Outline`, `Palette keys`, `Visible`, `Enabled`, `Missing`), exact `#rrggbbaa` colors, `Yes`/`No` display and enabled state, `None` optional cells, `—` + localized Missing reasons, tab/newline/CR/quote/backslash TSV escaping, the existing clipboard seam, atomic `minimap_legend.tsv` writes under 1,024-row/1 MiB caps with directory targets and refusal paths that preserve the final file, 36 EN/DE keys under `base.ui.minimap.legend_export.*`, and no entry/legend/layer/view/store/save mutation (`MINIMAP_LEGEND_EXPORT`, `scripts/smoke_minimap_legend_export.sh`) |
| World build loop | `GAMEPAD_PLAYTHROUGH status=ok steps=7 menu=1 library=1 place=1 rotate=1 build=1 save=1 focus=1` | Pad-only menu → library → ghost → rotate → place → save; a focused Control exists after every transition; the save lands in the temp user dir |
| Bulldoze | `BULLDOZE status=ok checks=24 early=1 late=1 escrow=1 road=1 occupied=1 cancel=1 ledger=1` | Red target outline, exact name/refund in the HUD and screen-reader name, confirmation-only rules, resident displacement, cancel-without-change, authoritative treasury deltas, and no pulse under Reduced motion |
| Bus stop markers | `BUS_MARKERS status=ok checks=<n> stops=1 riders=1 stable=1 reduced=1 readonly=1 pad=1 i18n=1` | `Ctrl+M`, the focusable **Bus markers** HUD button, or pad MISC1 toggles read-only stop posts and deterministic rider capsules over active transit lines; Reduced motion pins the rider phase; toggling never changes transit, placement, or economy checksums; save/load clears markers; photo mode hides and restores the layer, chip, and button; EN/DE legends and bounded screen-reader labels |
| Bus line copy/export | `BUS_LINE_EXPORT status=ok checks=165 copy=1 export=1 full=1 stops=1 schedule=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` + `BUS_LINE_EXPORT_SMOKE OK ...` | `Ctrl+L`/**Edit lines** adds focusable **Copy** and **Export TSV** actions (Ctrl+C from any focus while open; Left/Right or pad switch the pair; Enter/Space/A/click activate; Apply/Duplicate/Delete/Cancel ring/chords/confirm behavior preserved) over every modeled transit line plus one detail row per stop in deterministic ascending-id/stop order independent of the 64-line visible cap, selection, scroll, and payload order. Localized 18-column escaped TSV (`Type`, `Line ID`, `Name`, `Label`, `Stop`, `X (m)`, `Z (m)`, `Stops`, `Capacity`, `Headway (s)`, `Fare`, `Service start (min)`, `Service end (min)`, `Service hours`, `Service window (min)`, `Service window (s)`, `Checksum`, `Missing`) uses `—` plus explicit localized reasons for absent/invalid fields and full-day/min/max/stop-coordinate gaps, never fabricated values; Copy records exact text with honest headless clipboard status; Export writes atomic `.tmp`+rename `user://exports/bus_lines.tsv` with injectable directory/bounds, 1,024-row/1 MiB caps, overwrite/dir targets, and closed/hidden/empty/unavailable/oversize/IO refusals without clobbering; bounded status ≤160/live ≤120/a11y copy, EN/DE/pseudo parity under adjacent `base.ui.bus.editor.*` keys, preserved RTL, and unchanged transit/placement/economy/save/selection state |
| Land value world overlay | `LAND_VALUE_OVERLAY status=ok checks=<n> bands=1 rent=1 legend=1 toggle=1 empty=1 readonly=1 pad=1 i18n=1` | `Shift+V`, the focusable **Land values** HUD button, or pad MISC4 toggles a read-only pooled footprint layer coloured by land-value band or rent level relative to the average; Esc/B close and return focus; old no-land-value worlds show an empty legend with the reason, photo mode hides/restores the layer and buttons, the 0.5 s refresh and mode switches leave every checksum unchanged, the overlay is static under Reduced motion, and EN/DE labels plus a polite ≤120-character a11y bound hold |
| Building batch repair | `REPAIR_ALL status=ok checks=<n> preview=1 count=2 confirm=1 charge=1 atomic=1 funds=1 persist=1 cancel=1 pad=1 i18n=1` | F1 **Maintenance** section shows eligible damaged count, localized total cost, and per-reason skips from a read-only preview; **Repair all** opens a Cancel-default inline confirm naming the exact count and cost, charges the total once, resets both conditions/anchors, announces through toast + live region, persists across save/load, refuses zero-eligible/insufficient funds atomically with existing codes, hides/blocks in photo mode, reveals instantly under Reduced motion, restores focus on Cancel/Esc/B, and keeps EN/DE labels plus pseudo-expanded a11y names within 120 characters |
| Age roadmap copy/export | `AGE_ROADMAP_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` + `AGE_ROADMAP_EXPORT_SMOKE status=ok` | F1 **Age roadmap** adds focusable **Copy** and **Export TSV** actions (Ctrl+C while the section owns focus, Left/Right switch, Enter/Space/A/click activate, existing five-row ring/Esc/B/photo behavior unchanged). Export covers the full modeled roadmap independent of payload order: summary progression/catalog fields, all five ages in Wood → Masonry → Industrial → Modern → Information order with threshold/state/state code/materials/starter count/list, and every starter blueprint sorted by stable fields with Age/Name/Category/System/Stories/Footprint/Capacity/Jobs/Cost/Available rows in localized 5-column TSV (`Section`, `ID`, `Field`, `Value`, `Missing`) with `—` + explicit localized missing reasons, standard TSV quoting, and trailing newline. Writes atomically via `.tmp` + rename to `user://exports/age_roadmap.tsv` (injectable directory/bounds, 1,024 rows / 1 MiB caps, overwrite/dir targets, IO refusals), headless clipboard fallback, bounded ≤160 status / ≤120 polite live announcements, EN/DE/pseudo a11y names/descriptions within 120/240, and unchanged store/save checksums (`scripts/smoke_age_roadmap_export.sh`; docs/57 §5.14) |
| Stalled construction chip | `STALLED_CHIP status=ok checks=<n> click=1 cycle=1 wrap=1 zero=1 focus=1 readonly=1 pad=1 i18n=1`; `STALLED_CHIP_GROUP status=ok checks=<n> small=1 large=1 cycle=1 clamp=1 bounded=1 pref=1 photo=1 pad=1 readonly=1 i18n=1` | The passive count chip stays pointer/focus transparent, with an attached focusable **Inspect stalled** button; `Ctrl+H` (or pad MISC2) cycles currently stalled sites in ascending site id order with an `index/total` and building-name hint, wraps after the last, focuses the camera through the existing notification anchor (instant under Reduced motion), announces politely through a bounded ≤120-character live region, handles zero sites as a graceful status no-op, hides/refuses in photo mode, preserves passive counting with the construction preference Off, and never mutates stores, saves, or checksums; above 99 stalled sites the chip/button switch to locale-grouped compact copy (`120 stalled · 1/120`, `Inspect stalled (120)` / DE `120 stockend`, `Baustelle prüfen (120)`), counts above 9,999 use the bounded `9,999+` overflow summary, chip/button/live strings stay ≤120 characters with only the focused placement read, cycling/wrap and count-change cursor clamping stay deterministic, and dropping back to 99 or fewer restores the original copy; the attached focusable **Copy** / **Export TSV** pair joins the same ring (A activates, B returns to the build strip), exports every stalled site in ascending id order as localized 9-column TSV independent of the cycle cursor, uses the injectable clipboard seam and an atomic `user://exports/stalled_sites.tsv` write with 1,024-row / 1 MiB caps, keeps ≤120-character status/live copy, hides/refuses in photo mode, and never mutates construction state (`STALLED_EXPORT status=ok checks=<n> copy=1 export=1 order=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`); EN/DE labels |
| Autosave hot-swap | `AUTOSAVE_HOTSWAP status=ok checks=10 apply=1 off=1 reset=1 nosave=1 persist=1` | 30 s → 5 min updates the interval and accumulator, Off disables without writing, re-enable does not save immediately, preview is not persisted, reload restores the saved cadence |
| Save As dialog | `SAVE_AS status=ok checks=61 empty=1 occupied=1 confirm=1 cancel=1 focus=1` | Three slot rows with name/`Pop · Day`/occupied marker, name field, Save/Cancel, inline overwrite confirmation (Cancel default), Esc/Cancel writes nothing, focus returns to the Save As row, and a pad-only save completes |
| Quit-to-main-menu confirmation | `QUIT_CONFIRM status=ok checks=48 cancel=1 confirm=1 dirty=1 focus=1 pad=1 instant=1` | Cancel-first modal, Esc/B and Cancel return focus to the Main Menu row without leaving, confirm calls the callback once and unpauses, dirty copy names the unsaved loss, clean copy is plain, pad-only path works, Reduced motion settles before the first frame |
| Photo mode | `PHOTO_MODE status=ok checks=15 hide=1 freeze=1 camera=1 edit=1 shot=1 restore=1 pad=1`, `PHOTO_FILTERS status=ok checks=12 cycle=1 restore=1 caption=1 i18n=1 instant=1`, `PHOTO_LENS status=ok checks=8 fov=1 tilt=1 clamp=1 restore=1 i18n=1`, `PHOTO_GALLERY status=ok checks=12 capture=1 list=1 nav=1 delete=1 cancel=1 corrupt=1 pad=1 i18n=1`, `PHOTO_TIME status=ok checks=11 day=1 night=1 readonly=1 restore=1 capture=1 i18n=1 pad=1` | Every HUD/overlay/outline hides and the prior mixed visibility restores exactly, the sim clock freezes and resumes at the remembered rate, edits are refused, F12 writes a timestamped never-overwriting PNG with a toast and a `Photos · N` counter, G cycles five filters, brackets/comma/period and the D-pad set lens FOV/tilt, Z/X and pad LB/RB scrub a photo-only time of day through the procedural sky gradient (even with day/night Off) with a static hidden-for-capture EN/DE readout, L/pad Y browses the newest 24 photos with preview, Cancel-default delete, corrupt-skip, and zero/missing-folder states, pad L3 toggles, and the render and simulation checksums are unchanged |
| Photo gallery cache | `PHOTO_GALLERY_CACHE status=ok checks=<n> grid24=1 reopen=1 bound=1 mtime=1 size=1 delete=1 corrupt=1 missing=1 access=1 hits=<n> decodes=<n> entries=<n> limit=<n> bytes=<n> limit_bytes=<n>`; `PHOTO_THUMB_CACHE status=ok checks=<n> hit=1 miss=1 invalidate=1 corrupt=1 evict=1 delete=1 bounded=1 readonly=1 sweep=1 global=1` | Two-level bounded thumbnail cache. L1 is the in-memory LRU (24 entries / 8 MiB approximate pixel data) keyed by path + mtime + size + load settings: first open of a 24-photo grid decodes 24, reopen/refresh hits 24 with 0 decodes and the same texture; mtime, size, delete, and vanished-folder invalidation; corrupt files skipped and never cached. L2 is a persistent encoded-PNG store under `user://photo_thumb_cache/<sha256(folder)>/` with the same identity: a fresh gallery session (next open or app launch) hits every unchanged photo from disk with 0 decodes, changed/replaced/deleted photos are pruned, corrupt L2 files are counted, removed, and replaced by a fresh decode (never a crash), failed reads/writes degrade silently to a decode, the store is bounded by entry count and bytes (96 entries / 16 MiB default) with deterministic oldest-write-first eviction and a filename tie-break, and `clear_disk_cache()` removes it safely. The sharded store is globally bounded too (8 shards / 32 MiB default): cache initialization prunes shards whose source folder no longer exists (a per-shard `source.txt` marker maps the sha256 directory back to its folder; markerless legacy shards are kept but still budgeted), removes and counts corrupt/unreadable shard files, and evicts oldest-write-first across every shard with a shard-name then filename tie-break until both global ceilings hold; under the ceilings no entry needed by an existing photo is touched, eviction is deterministic for a fixed file set, and failures are counted, never fatal. `set_sweep_bounds()`/`sweep_disk_cache()` are the deterministic test hooks, `cache_sweep_*` accessors expose runs, stale shards, evictions, corrupt files, post-sweep shard/byte totals, and limits, and `clear_all_thumbnails()` removes every shard. It never writes into the photo folder. (`scripts/smoke_photo_gallery.sh`, `scripts/smoke_photo_thumb_cache.sh`) |
| Photo gallery slideshow | `PHOTO_GALLERY_SLIDESHOW status=ok checks=<n> next=1 prev=1 first=1 last=1 sync=1 a11y=1 pad=1 i18n=1` | Preview slideshow steps/wraps previous/next (Left/Right, D-pad, LB/RB), clamps Home/End to first/last, updates texture/caption/live preview announcement and localized hint/a11y, syncs grid focus, skips/prunes vanished or corrupt neighbors, reuses cached thumbnails, deletes a previewed photo to its adjacent neighbor or closes when empty, and stays within the EN/DE 120-character pseudo bound (`scripts/smoke_photo_gallery.sh`) |
| Photo gallery delete all | `PHOTO_GALLERY_DELETE_ALL status=ok checks=<n> button=1 confirm=1 cancel=1 pad=1 empty=1 full=1 partial=1 missing=1 safety=1 cache=1 focus=1 i18n=1` | Focusable **Delete all** action in the grid/Sort/Copy path/Copy metadata/Export TSV/Delete all ring (enabled only with readable entries); Cancel-default confirmation with Delete all action label, Cancel/Esc/pad B focus restore, empty/missing-folder refusal status, deterministic best-effort deletion of only the listed in-root readable PNGs with removed/failed/total counts, failed/unreadable/nested/outside files untouched, cache/preview invalidation, refreshed empty state/focus, and bounded EN/DE a11y/live copy (`scripts/smoke_photo_delete_all.sh`) |
| Photo gallery copy path | `PHOTO_COPY_PATH status=ok checks=<n> copy=1 path=1 preview=1 empty=1 focus=1 pad=1 i18n=1 readonly=1` | Focusable **Copy path** action between Sort and Copy metadata in the gallery action bar (`grid → Sort → Copy path → Copy metadata → Export TSV → Delete all`), visible/enabled/focusable only while open on a readable selected entry with grid/root focus fallback otherwise; copies the exact absolute OS path (`ProjectSettings.globalize_path(selected_path())`) for the grid selection and synced preview photo via click/Enter/Space/A/pad A/Ctrl+C, with a headless/injectable clipboard seam that records exact text/request/result and reports unavailable honestly; world Ctrl+C consumed only while the gallery is open; EN/DE bounded a11y/status/live copy, UiDirection RTL mirroring, and unchanged photos/files/cache/checksums (`scripts/smoke_photo_copy_path.sh`) |
| Photo gallery metadata export | `PHOTO_METADATA_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` | Focusable **Copy metadata** and **Export TSV** actions beside Copy path in the gallery ring; full modeled photo list exported in stable path/name order independent of active sort, selection, slideshow, and preview; localized summary/header rows and fixed 7 columns (Index, Name, Path, Size (bytes), Availability, Missing, Reason), standard TSV quoting/escaping, `—` plus explicit localized Missing reasons for absent/invalid fields, headless/injectable clipboard recording exact TSV, atomic `.tmp` + rename to `user://exports/photo_gallery.tsv` (injectable directory, 1,024-row / 1 MiB caps, deterministic overwrite), closed/hidden/empty/unavailable/oversize/directory/IO refusals, focus/pad/Enter/Space/A/click routing with Ctrl+C preserving Copy path, EN/DE and pseudo bounds, RTL, and unchanged photos/cache/saves/checksums (`scripts/smoke_photo_metadata_export.sh`) |
| Widget contrast | `CONTRAST_AUDIT status=ok modes=5 themes=3 rows=281 min=4.52 fails=0 large=18` | WCAG AA ratio for main-menu, Settings, save slots, pause, HUD, performance HUD, advisor, editor, migrated dashboard, chat, bus lines, first-hour guide, and faint/disabled text in all five colour modes and all three theme modes (`scripts/smoke_contrast_audit.sh`) |

Keyboard and gamepad coverage is tested per surface: menus, pause, campaign panel, editor palette/dialogs, chat panel, settlement screens, and the district panel. The gamepad-only build loop is now a deterministic contract rather than a manual-only check: `GAMEPAD_PLAYTHROUGH status=ok steps=7 menu=1 library=1 place=1 rotate=1 build=1 save=1 focus=1`.

### Read-only minimap controls

The open corner minimap (`M` in Mayor view) is a focusable read-only control. Clicking it or pressing `Tab` focuses it (`FOCUS_ALL`); the panel, **Layer**, **Zoom +**, **Zoom −**, **Reset**, **Copy**, **Export TSV**, **Key Copy**, and **Key Export** form a local focus ring whose `Tab`/`Shift+Tab` (and button-focused `Up`/`Down`) wrap (Left/Right switch within each action pair; Ctrl+C copies the layer export normally and the legend key while a key action is focused), and pad `LT`/`RT` zoom while it is open regardless of focus.

| Input | Behaviour |
|---|---|
| Left click inside the map square | Recentres the Mayor camera to the matching world point (inverted shared world→panel transform, clamped to the fitted city/camera bounds). Only this handled click is consumed: it never places a building or writes world state |
| Left click outside the map square / while closed | Ignored for recentre and still passes through to the world as before |
| `Enter` / keypad `Enter` / pad `A` on the focused panel | Recentres the camera to the visible map centre, clamped to the fitted bounds |
| Middle-drag, arrow keys while focused | Pan the session view; never leaves the fitted city rect |
| Wheel, `+`/`=` or `-` while focused, pad `LT`/`RT`, `Home`/`0` | Zoom 0.5x–4x in single steps, or reset to the fitted 1x view; clamp/default refusals keep focus and announce locally |
| Focusable **Zoom +** (`+`), **Zoom −** (`−`), **Reset** (`↺`) buttons; `Tab`/`Shift+Tab`/`Up`/`Down` ring; `Left`/`Right`/`Enter`/`Space`/`A` activation | Compact controls outside the map square join the panel and Layer button in one local focus ring (wrap; no activation leak to world actions). Buttons show unavailable state via dimming/tooltips/a11y descriptions and never drop focus at MIN/MAX/default. Focused D-pad/pad `A` mirror the controls; `LT`/`RT` are unchanged |
| On-panel **Layer** button, `L` while the panel has focus, pad `X` while the panel/button has focus | Cycle Base → Services → Traffic → Zones → Districts → Transit → Events → Base; local to the focused minimap only (plain `L` stays the world loan shortcut otherwise), focusable in the local Tab/D-pad ring, with a polite bounded live announcement. Selection is session-only and survives hide/show; `Esc`/`B`/`M` keep their existing behavior |

The camera snaps in one step with no Tween, so Reduced motion adds no branch; layer redraw is static with no animation. The EN/DE hint line, legend, button/tooltip/live-region copy, a11y names/descriptions, and view description stay bounded within the 120/240-character pseudo limits (18 new `base.ui.minimap.*` keys; world table **4681 → 4699**, shared floor unchanged in this slice), missing/empty layer data reads `—` with a reason, RTL mirrors the control row through the inherited layout direction, and nothing in this panel writes a profile, save, bridge, or checksum. `MINIMAP_ZOOM status=ok checks=<n> in=1 out=1 reset=1 clamp=1 layer=1 pan=1 focus=1 pad=1 rtl=1 photo=1 readonly=1 i18n=1` plus `MINIMAP_ZOOM_SMOKE OK` is printed by `scripts/smoke_minimap_zoom.sh` (fixture plus isolated real world, EN/DE/pseudo, RTL, 150% layout, photo/closed refusal, unchanged checksums/save); existing `MINIMAP_LEGEND` focusables count expectation updated to eight and `MINIMAP_CONSTRUCTION` now compares the localized hint key. `MINIMAP_RECENTRE status=ok checks=<n> click=1 clamp=1 outside=0 readonly=1 pad=1 i18n=1` is printed by `scripts/smoke_minimap.sh` beside the existing `MINIMAP` and `MINIMAP_VIEW` lines; `MINIMAP_LAYERS status=ok checks=<n> base=1 services=1 traffic=1 zones=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1` is printed by `scripts/smoke_minimap_layers.sh`; `MINIMAP_DISTRICTS status=ok checks=<n> districts=1 settlements=1 legend=1 cycle=1 empty=1 pad=1 readonly=1 i18n=1` is printed by `scripts/smoke_minimap_districts.sh`; `MINIMAP_TRANSIT status=ok checks=<n> lines=<n> cycle=1 empty=1 color=1 coordinates=1 pad=1 readonly=1 i18n=1` is printed by `scripts/smoke_minimap_transit.sh`; `MINIMAP_COLOR_MODE status=ok checks=<n> modes=5 off=1 live=1 layers=7 invariants=1 photo=1 readonly=1 i18n=1` is printed by `scripts/smoke_minimap_color_mode.sh` (with `MINIMAP_COLOR_MODE_SMOKE OK`); `MINIMAP_CONSTRUCTION status=ok checks=<n> sites=1 completed=1 order=1 skip=1 cap=1 legend=1 hide=1 pad=1 photo=1 reduced=1 readonly=1 i18n=1` is printed by `scripts/smoke_minimap_construction.sh` (with `MINIMAP_CONSTRUCTION_SMOKE OK`); `MINIMAP_EVENTS status=ok checks=<n> active=1 upcoming=1 order=1 skip=1 cap=1 legend=1 hide=1 pad=1 photo=1 reduced=1 readonly=1 i18n=1` is printed by `scripts/smoke_minimap_events.sh` (with `MINIMAP_EVENTS_SMOKE OK`); `MINIMAP_LEGEND_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` is printed by `scripts/smoke_minimap_legend_export.sh` (two deterministic isolated runs, with `MINIMAP_LEGEND_EXPORT_SMOKE OK`).

### Gamepad build loop

`InputBindings.ensure_gamepad_bindings()` adds the standard **A**/**B** face buttons to the built-in `ui_accept`/`ui_cancel` actions once per process (idempotent, no custom action). The world placement scene exposes these defaults; the non-movement rows are
rebindable from **Settings → Rebind gamepad buttons** (`[pad_actions]`) and
read live on the next press:

| Pad control (default) | Action | Rebindable row |
|---|---|---|
| D-pad / left stick | Move the placement ghost (2 m steps) and orbit the mayor camera with it | reserved movement/navigation |
| A | Place the selected blueprint / accept the focused control | `pad_build` → `build` |
| B | Cancel / open the pause overlay / resume from pause | reserved navigation (`ui_cancel`) |
| X | Rotate the ghost 90° | `pad_rotate` → `rotate` |
| Y | Open the blueprint library picker (content-addressed packages) | `pad_library` → `library` |
| Back | Focus the bottom time cluster; A/D-pad + A reaches Pause / 1× / 2× / 4× | `pad_time_focus` → `time_focus` |
| Start | Open the pause overlay, where D-pad + A reaches **Save Now** | `pad_save` → `save` |
| RB | Focus the open detail card (standalone tap cycles the heatmap metric while the heatmap is open) | `pad_detail` → `detail` |
| R3 (right stick click) | Focus the first-hour guide (same as `F11`); D-pad + A reaches Collapse, Show me, **Reset steps**, and **Skip guide**, B releases focus | `pad_guide` → `guide` |
| MISC1 | Toggle bus-stop markers (same as `Ctrl+M`) | fixed |
| MISC2 | Cycle stalled construction sites (same as `Ctrl+H` or the focusable **Inspect stalled** chip button) | fixed |
| MISC3 | Open the research tree (same as `Ctrl+R`) | fixed |
| MISC4 | Toggle the read-only land-value/rent overlay (same as `Shift+V`) | fixed |
| MISC5 | Toggle bulldoze mode (Delete / bulldoze) | `pad_delete` → `delete` |
| LB | Tap toggles the heatmap; held with D-pad stores a camera view | fixed |
| L3 (left stick click) | Toggle photo mode | fixed |
| D-pad + LB/RB | Store/recall camera view 1–4 | fixed chord |

Every transition keeps a visible, focused Control: the menu button, the library row, the focusable build strip, or the pause row. The keyboard shortcuts (`R`, `B`, `F5`, `Esc`, mouse placement) are unchanged. `X` now toggles bulldoze mode and the developer terrain raise moved to `Ctrl+X`; Shift+X keeps the dashboard settlement-release chord.

The editor uses the same live map: `pad_build` (default `A`) activates its
focus ring / accepts, `pad_snap` (default `RB`, editor-only) toggles snapping,
and `pad_delete` (default `MISC5`) removes the voxel under the crosshair. The
Blueprints library and New dialogs keep A/B/D-pad navigation. `GAMEPAD_REBIND
status=ok checks=<n> default=1 capture=1 persist=1 conflict=1 cancel=1 reset=1
live=1 overlay=1 isolate=1 readonly=1 i18n=1` (`scripts/smoke_gamepad_rebind.sh`)
covers defaults, Settings capture (button only, not stick), Esc/B and delta
timeout cancel, conflict/invalid/reserved rejection, `[pad_actions]`
persistence and legacy defaults, Reset, live world/editor dispatch, the
controls overlay/help Pad columns, profile isolation, unchanged save bytes and
world checksums, and bounded EN/DE copy.

### Bulldoze controls

| Input | Action |
|---|---|
| `X` / HUD **Bulldoze** / pad `delete` (default `MISC5`) | Toggle bulldoze mode; the ghost hides and the target gets a red outline |
| Mouse right-click | Select a building as the target |
| Mouse left-click / `Enter` / pad **A** | Arm the confirmation when the quote requires one; a second press removes |
| `Esc` / pad **B** | Cancel the armed confirmation first; with nothing armed, leave bulldoze mode |

The HUD readout and the **Bulldoze** button's screen-reader name both carry the target name and exact refund. Confirmation is required only when the refund is zero or the target is a completed building; an occupied building also always confirms and states how many residents will be displaced. Cancel leaves placements, treasury, population, and checksums untouched. The red outline pulses only when Reduced motion is Off; with it On the emission is constant. There is no bulldoze undo, so `Ctrl+Z` never restores a demolished target. The refund itself is resolved and credited in Rust through `Economy::refund_construction`; the shell only displays the quote.

### Road runs

Road mode (`G`) uses the same primary action for a run: press-and-drag with the left button (release commits), or click start then end, or press `Enter` / pad `A` twice with the ghost on the start and end cells. The preview shows the run length and live cost before commit; water, a collinear duplicate/overlap, an out-of-bounds cell, or an unaffordable run greys the preview and names the same error code a single placement returns. `Esc`, right-click, or pad `B` cancels an armed run without placing (with no run armed they leave road mode), and `Ctrl+Z` removes the last committed run and refunds the exact charge. The preview uses one fixed MultiMesh, so a cursor move updates instance transforms instead of rebuilding a mesh, and its soft pulse is disabled when **Reduced motion** is On. No new keyboard or pad binding is introduced.

### Notification history centre

Every toast the world shows is also recorded by `godot/toast_center.gd`, a
bounded in-memory model owned by the world scene. The pause overlay's
**Notifications** row opens it as a modal list inside the same overlay, so it
works while the tree is paused and never changes the pause state itself.

| Rule | Behaviour |
|---|---|
| Order and cap | Newest first; the model keeps the last `MAX_ENTRIES = 50` and drops the oldest on overflow |
| Severity | `info`, `warning`, or `error`, localized (`Info`, `Warning`, `Error`) |
| Dedupe | The newest entry absorbs an identical text, severity, and category fired in the same simulated second; the row shows `×<count>` |
| Time | Entries store the simulated day and `HH:MM` they fired at. Recent ages read `just now` / `2 min ago`; older ones show `day 4 · 09:12`. Time comes from `world._game_seconds` (60 simulated seconds per day), never the wall clock |
| Clear all | Empties the model, removes the persisted acknowledgement file, shows the empty state, and disables itself until a new toast arrives |
| Persistence | The history itself is never in the save file; it survives open/close and resets in memory on city load and New City. Acknowledged keys persist per profile in dedicated atomic `notifications.cfg` (128 accepted keys max / 96 chars each; independent of `settings.cfg`, saves, and checksums). Clear all removes the file; New City/Restart City remove it to re-arm unread state; city load keeps the profile's accepted keys |
| Unread badge and acknowledgement | Each row carries an additive bounded `seq` and deterministic stable `ack_key` (`s<seq>:<category>:<severity>:d<day>:t<tick>:<12-hex prefix>` over category/severity/day/simulated tick/normalized anchor/bounded message — never wall clock or localized text alone). The pause overlay's **Notifications** entry shows an unread count badge (`N`, hidden at 0 and in photo mode, `99+` overflow helper) and its screen-reader name/description include the count. Opening the panel marks every current row acknowledged and persists the bounded key set; new toasts while closed, or after acknowledging, increment unread again. Rows keep their order, filters, and actions unchanged |
| Keyboard/pad | Up/Down, Tab/Shift+Tab, the D-pad, and the analog stick move a closed ring over rows → category filter → severity filter → Sort → search → Copy/Export → Clear all (when enabled) → Close. Enter, Space, or pad A cyclically activates the focused row, filter, sort, or action; Left/Right (keyboard, D-pad, or analog stick) step the focused filter or sort backward/forward. A row with a world anchor closes the panel and overlay through the normal resume flow, while Clear all and Close do what their labels say. Focus stays on the activated filter or sort across refresh. Esc/B closes the panel back to the Notifications row while leaving the pause overlay open and paused |
| Screen reader | Each row's `accessibility_name` reads `Severity, message, time` (comma separators); notification a11y copy is bounded at 120 characters even under pseudo expansion. The status line is a polite live region and names the localized reason for disabled, stale, cleared, or refused rows. The panel, hint, status line, and both actions are labelled |
| World focus | An optional anchor (position or cell + radius) travels with the stored row. An anchored row renders `· Look` and its description says it moves the camera. Enter/Space/A or a click validates the row snapshot and anchor, closes the panel, calls `resume()`, restores the build strip's focus, and eases the Mayor camera to the anchor through `MayorCamera.ease_to_view` (the camera-preset path). A row without a usable anchor stays visible and focusable but muted and non-actionable: it has no Look action, its description and activation status give the localized `No camera location is recorded for this notification.` reason, and activating it keeps the panel open, the tree paused, and the camera still. A stale/replaced/out-of-range row or a missing/refused callback keeps the panel open and paused with the localized stale reason and never guesses a target. The anchor is normalized to `x, y, z, radius, cell_x, cell_z`; malformed or non-finite input is dropped instead of guessed |
| Payload | `to_payload()` / `restore()` round-trip the bounded history (50 entries, 240-character messages, fixed six-field anchors, additive category, bounded `seq`, and deterministic `ack_key`). The world still never writes the history into the save file; the serializer exists so a restored or captured history focuses the same cell and matches persisted acknowledgements. Entries recorded before categories existed restore as `system`, legacy rows derive deterministic keys, and no save schema or checksum changes |
| Filters | Two focusable controls below the list cycle **Category** (`All` plus the five authoritative `MenuSettings.NOTIFICATION_CATEGORIES`: Construction, Economy, Citizens, Multiplayer, System) and **Severity** (`All`, Info, Warning, Error). Filtering is deterministic and display-only: it keeps newest-first order, never reorders or mutates stored entries, and combines category AND severity. Errors fold into System regardless of the emitting flavour. With history present but no matching row the list shows the distinct localized empty-filter copy (`No notifications match these filters.` / `Keine Benachrichtigungen passen zu diesen Filtern.`) instead of the no-history `No notifications yet.` state; the polite live status announces the active filter result or no-match copy, and Clear all still clears the whole model |
| Sort | A focusable **Sort** control below Severity cycles **Newest** (default, preserves the existing newest-first arrival order), **Oldest** (reverse chronological), **Severity** (Error > Warning > Info), **Category** (canonical category bucket order: Citizens, Construction, Economy, Multiplayer, System), and **Name** (case-folded message A–Z). Filters and search apply first, then the sort; the displayed rows, Copy, and Export TSV all use the same ordered filtered history. Equal primary keys (same severity/category/name) tie-break deterministically by newer simulated day/time, then higher `seq`, then stored arrival order, so repeated refreshes/reopens never reorder tied rows arbitrarily. Sort is session-only read-only presentation state (reset to Newest on a fresh world), announces through the existing bounded polite status line, labels itself `Sort: {value}` with EN/DE keys under `base.ui.notifications.sort.*`, and never mutates history, saves, wire state, or acknowledgements |
| Reduced motion | Opening the panel goes through `UiMotion`; with the setting On it appears with no Tween and focus is on the newest entry immediately. A notification fly-to uses `UiMotion.camera_duration`, so it applies the final pose in the callback frame with no Tween |

The visible toast line is still one-at-a-time, but every toast also reaches a
dedicated accessibility live region (`godot/toast_a11y.gd`). Announcements are
queued one at a time and held for 2 s each, so a rapid burst cannot interrupt
the sentence being read or drop an item. Informational and completion toasts
are polite; errors are assertive. An identical text repeated inside 2 s is
announced once (the history keeps its own same-simulated-second count with
`×<count>`). The region is a 1×1 zero-alpha Label with `FOCUS_NONE` and
`MOUSE_FILTER_IGNORE`, so it is absent from the frame, pointer input, screenshots,
and benchmark checksums. Setting **Screen reader announcements** to Off clears
the queue and the region; opening **Notifications** while a toast is live does
not enqueue it again because the panel already has its own labelled controls.

Construction completions use the same sink, history, and live region. One
completion names the building and its containing named district; a
single-district burst reads `N buildings completed in District`; an
all-outside burst stays `N buildings completed`; a partial or mixed burst
groups deterministically in one bounded line, for example `2 buildings
completed in Market District, 1 elsewhere.` Named groups order by count
descending then name ascending, cap at three itemized districts, show outside
sites as `N elsewhere`, and fold omitted sites into a singular/plural
`and N other(s)` tail; the rendered line is clipped to the 120-character
toast/live-region budget and the toast history keeps its 240-character cap.
Empty or missing district names fold into the outside count instead of leaving
separators. The construction preference Off / Banner / Banner + history and the
load baseline behave as above, and the line is presentation-only: it changes
no placement, construction, population, or district-policy checksum
(`scripts/smoke_construction_a11y.sh`, `scripts/smoke_completion_groups.sh`).

`TOAST_A11Y status=ok checks=55 polite=1 assertive=1 queue=1 dedupe=1 hidden=1
toggle=1 bench=1` (`scripts/smoke_toast_a11y.sh`) drives the real world toast
sink and Accessibility row. A recorded platform screen-reader read remains
outstanding.

`TOAST_CENTER status=ok checks=67 history=1 dedupe=1 clear=1 focus=1 pad=1 instant=1 reset=1`
(`scripts/smoke_toast_center.sh`) boots the real world and pause overlay and
asserts every rule above, including that a toast does not move the save
signature. A manual platform screen-reader read remains outstanding.

`TOAST_FOCUS status=ok checks=63 target=1 noTarget=1 camera=1 pad=1 restore=1
persist=1 instant=1` (`scripts/smoke_toast_focus.sh`) boots the same world and
drives a real anchored toast through the panel: the camera eases onto the
recorded cell, a row without an anchor does nothing, the D-pad plus A activate
the row, focus returns to the build strip, a serialized/restored history
focuses the same cell, and Reduced motion snaps with no Tween. Anchored
emitters are the guided construction-complete/add-trade toast, single
construction completions, stalled sites, fire/condition warnings, and the
camera-view-saved toast; every site-less call site stays non-actionable rather
than guessing a coordinate.

`NOTIFICATION_ACTIONS status=ok checks=<n> anchor=1 activate=1 disabled=1
stale=1 pad=1 reduced=1 readonly=1 i18n=1` + `NOTIFICATION_ACTIONS_SMOKE OK`
(`scripts/smoke_notification_actions.sh`) pins the expanded contract: anchored
rows activate with Enter/Space/A/click through the normal resume flow, rows
without usable anchors stay visible but muted/non-actionable with a localized
reason, stale/replaced/refused rows stay open and paused with a stale reason
and no camera move, D-pad navigation and Clear all/Close/Esc/B are unchanged,
Reduced motion snaps, EN/DE/pseudo copy stays bounded at 120 characters, and
every world store checksum stays fixed through open, refusal, activation, and
clear.

`NOTIFICATION_FILTER status=ok checks=<n> category=1 severity=1 empty=1 pad=1
focus=1 i18n=1` + `NOTIFICATION_FILTER_SMOKE OK`
(`scripts/smoke_notification_filter.sh`) drives the real world toast sink and
pause overlay. It proves additive category recording/sanitization and legacy
`system` restore, same-second dedupe separated by category, category and
severity cycling through All plus every authoritative choice by keyboard,
Space, D-pad, A, and click with focused-control retention, combined
category+severity filtering in chronological order (including errors folding
into System), the distinct localized empty-filter state while the stored
history and Clear all remain intact, closed-ring Tab/D-pad/Esc/B traversal,
EN/DE labels/status copy, pseudo-expanded filter labels, descriptions, status
and empty copy within 120 characters, and unchanged history payload and world
store checksums with no save write. The filter selection is session-only
presentation state; the stored history itself is unaffected by cycling,
closing, or reopening. Existing `PAUSE_MENU status=ok checks=70 a11y=1 focus=1
pad=1` (`scripts/smoke_pause_menu.sh`), `TOAST_CENTER status=ok checks=67 ...`,
and `NOTIFICATION_ACTIONS status=ok ...` markers stay green.

`NOTIFICATION_SORT status=ok checks=<n> time=1 oldest=1 severity=1 category=1
name=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1` +
`NOTIFICATION_SORT_SMOKE OK` (`scripts/smoke_notification_sort.sh`, isolated
temp `XDG_DATA_HOME`, `--profile notification_sort_smoke`, two deterministic
identical runs) pins the read-only sort contract. It seeds a real world toast
history with same-day/time equal-name and repeated-message ties, then proves
Newest preserves the existing arrival order and header, Oldest reverses
chronological order, Severity ranks Error > Warning > Info, Category groups by
canonical bucket, and Name sorts case-folded messages A–Z with deterministic
day/time/seq/arrival tie-breakers stable across refresh and reopen. Category
and severity filters and live search apply before sort; displayed rows,
headless Copy, and atomic overwrite-safe Export TSV match the same filtered/
sorted order while keeping the existing `# <title> — showing …` plus
category/severity/search header contract. The Sort control joins the closed
ring (search Up lands on Sort), keyboard/D-pad/Enter/Space/A/click cycle and
wrap while retaining focus, Esc/B close only the panel and session sort
survives reopen/reset on a fresh world, EN/DE labels and curated statuses
differ with no raw keys, pseudo-expanded sort a11y/status copy stays ≤120
characters, and history, world checksums, saves, profile acknowledgements, and
the legacy profile file stay byte-identical. The new
`base.ui.notifications.sort.*` keys bring the world table to **5731** keys
(delta +9; `scripts/check_locale.sh` stays read-only with floor 5293 and
reports missing_de=0/missing_en=0).

`NOTIFICATIONS_EXPORT status=ok checks=<n> copy=1 export=1 filter=1 search=1
empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1` +
`NOTIFICATIONS_EXPORT_SMOKE status=ok` (`scripts/smoke_notifications_export.sh`,
isolated temp `XDG_DATA_HOME`, `--profile notification_export_smoke`, injected
export directory) pins the notification Copy/Export contract: Copy and
Export act on the visible filtered rows (newest first) with the localized `# <title> — showing … notifications`
summary plus `# Category: … · Severity: … · Search: …` context and columns
Day, Time, Category, Severity, Anchor, Message, Count, Seq, and Ack key.
Headless Copy records the TSV and reports an unavailable clipboard status;
Export writes atomic deterministic `notifications.tsv` (temporary sibling plus
rename, 1,024-row/1 MiB bounds) and refuses empty/no-match/oversize/write-failure
lists with localized statuses without clobbering an existing file. Filtered
category, severity, search, whitespace, and combined results update headers and
counts to match the visible rows; the focus ring includes Copy/Export, keyboard
Enter/Space, pad A, Ctrl+C, typed-key search isolation, Esc/B close, Reduced
motion, RTL geometry, EN/DE/pseudo bounded copy, and unchanged history, world
checksums, saves, profile acknowledgements, and legacy profile file are proven.

`TOAST_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1
empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`
(`scripts/smoke_toast_export.sh`, two identical isolated runs) pins the toast
centre's own full-history export in `godot/toast_center.gd`. Unlike the panel's
filtered Copy/Export above, it always covers every modeled entry in
deterministic newest-first order (simulated day, later simulated second, higher
`seq`, then arrival index), independent of the panel's category/severity/search
filters, sort mode, scroll position, and selected row. One row per entry
carries Day, Time, Category, Severity, Anchor, Message, Count, Seq, and Ack key
with localized headers; absent or malformed fields render `—` plus a localized
`Missing` reason instead of an invented value. TSV cells quote tabs, LF, CR,
and quotes, and double backslashes so a literal `\t` never reads as a column
break. Copy records the exact text locally and uses an injectable clipboard
seam (headless and refused seams report an honest unavailable status); Export
writes atomically (`<path>.tmp` + rename) to `user://exports/notifications.tsv`
with an injectable directory and 1,024-row / 1 MiB caps that refuse with
`rows_cap` / `bytes_cap` (plus `mkdir_failed` / `open_failed` / `write_failed` /
`rename_failed`) without clobbering an existing file. Copy/Export stay
focusable in the existing history ring (Enter/Space/A/click, D-pad), the status
line is a bounded polite live region, Reduced motion is instant,
EN/DE/pseudo a11y copy stays within 120 characters, and neither the bounded
history, the world or save, nor the profile acknowledgement file changes. The
new `base.ui.notifications.export.*` EN/DE keys keep `scripts/check_locale.sh`
read-only and green without raising its floor.

`NOTIFICATION_UNREAD status=ok checks=<n> unread=1 badge=1 ack=1 clear=1 pad=1
i18n=1` and `NOTIFICATION_ACK status=ok checks=<n> persist=1 reload=1
isolate=1 corrupt=1 cap=1 readonly=1` (`scripts/smoke_notification_unread.sh`,
isolated temp `XDG_DATA_HOME`, `--profile notification_unread_smoke`) pin the
persisted acknowledgement contract: toasts increment unread only while closed
(dedupe does not double-count), the Notifications badge and its a11y
name/description carry the count and hide in photo mode, opening marks current
rows read and writes the bounded per-profile file, Clear all and New City restart
re-arm, filters/row actions/focus ring/Esc/B/pad behavior stay unchanged, and
EN/DE plus pseudo-expanded copy stays within 120 characters. The new
`base.ui.notifications.a11y.button_unread`,
`base.ui.notifications.a11y.button_unread_desc`, and
`base.ui.notifications.a11y.unread_badge` keys bring the world table to **3489**
keys (delta +3; `scripts/check_locale.sh` stays read-only with floor 3486 and
reports missing_de=0/missing_en=0). The same smoke proves stable
`seq`/`ack_key` round-trip, persistence across fresh store and world reload,
named-profile isolation leaving the legacy file byte-identical, clean fallback
for missing/corrupt/oversized/wrong-version/wrong-typed files, the 128-key cap
with oldest-drop, and unchanged world store checksums and save signature.

### 4.1 Widget contrast audit

`godot/contrast_audit.gd` is the single source for the audited tones. The widgets read the same constants, and `AUDIT_ROWS` lists each foreground/background pair with its text size and large-text flag. `audit_rows(mode, theme_mode)` resolves the mode-dependent accents and the theme-token rows, then `contrast_audit_smoke.gd` evaluates the table in `off`, `high_contrast`, `protanopia`, `deuteranopia`, and `tritanopia`, once for each theme mode (Dark, Light, and High contrast).

Thresholds are WCAG 2.1 AA: **4.5:1** for normal text and **3:1** for large text (24 px regular here). Translucent panels are audited at their near-opaque tone; the HUD stats column is an opaque `Design.SURFACE` card so bright terrain cannot wash out the label. Token-backed HUD rows resolve the active theme palette, so the light accessibility variant is audited instead of inheriting dark literals.

| Surface | Foreground / background | Size | Min ratio (all modes) | Threshold |
|---|---|---|---|---|
| Main menu title and Settings title | `TITLE_COLOR` / `PANEL_BG` | 46 / 26 px | 14.76 | 3.0 |
| Main menu subtitle | `MUTED_COLOR` / `PANEL_BG` | 14 px | 7.30 | 4.5 |
| Main menu buttons | `TEXT_COLOR` / `BUTTON_NORMAL_BG` | 20 px | 11.57 | 4.5 |
| Main menu hover/focus | `TITLE_COLOR` / `BUTTON_HOVER_BG` | 20 px | 10.16 | 4.5 |
| Main menu hint | `MUTED_COLOR` / `PANEL_BG` | 13 px | 7.30 | 4.5 |
| Main menu footer | `FOOTER_COLOR` / `PANEL_BG` | 12 px | 5.90 | 4.5 |
| Settings body | `MUTED_COLOR` / `PANEL_BG` | 14 px | 7.30 | 4.5 |
| Settings row labels | `TEXT_COLOR` / `PANEL_BG` | 16 px | 13.09 | 4.5 |
| Settings option values | `CONTROL_TEXT_COLOR` / `PANEL_BG` | 16 px | 12.46 | 4.5 |
| Settings value and status accents | `menu_accent(mode)` / `PANEL_BG` | 16 / 12 px | 7.25 | 4.5 |
| Pause title | `TITLE_COLOR` / `PAUSE_PANEL_BG` | 30 px | 16.02 | 3.0 |
| Pause buttons | `CONTROL_TEXT_COLOR` / `PAUSE_PANEL_BG` | 19 px | 13.52 | 4.5 |
| Pause note and hint | `MUTED_COLOR` / `PAUSE_PANEL_BG` | 13 px | 7.92 | 4.5 |
| Pause status | `PAUSE_STATUS_COLOR` / `PAUSE_PANEL_BG` | 14 px | 15.66 | 4.5 |
| Pause settings label | `PAUSE_SETTINGS_COLOR` / `PAUSE_PANEL_BG` | 15 px | 11.95 | 4.5 |
| Pause volume value | `PAUSE_VALUE_COLOR` / `PAUSE_PANEL_BG` | 14 px | 10.47 | 4.5 |
| Restart confirmation title | `PAUSE_CONFIRM_TITLE_COLOR` / `PAUSE_CONFIRM_BG` | 24 px | 15.52 | 3.0 |
| Restart confirmation body | `PAUSE_CONFIRM_BODY_COLOR` / `PAUSE_CONFIRM_BG` | 14 px | 11.79 | 4.5 |
| HUD stats, status, clock, chips, toast, save/modal tones, bulldoze, road width, build strip | `Design` token pairs (`text`/`text_muted`/semantic tones on `surface`, tinted chip fills, `surface_raised`, `accent`) | 12 / 14 px | 4.63 | 4.5 |
| HUD time cluster | `text` / `surface`, `accent` on the tinted paused banner, `on_accent` / `accent` pressed | 12 / 14 px | 5.86 | 4.5 |
| Minimap frame, controls, actions, hint, legend | `Design` token pairs on `surface`, `surface_alt`, and `surface_raised` | 8 / 11 / 14 px | 4.63 | 4.5 |
| Editor accent | `editor_accent(mode)` / `EDITOR_PANEL_BG` | 13 px | 5.43 | 4.5 |
| Faint / disabled text | `text_faint` / `surface`, `surface_alt`, `bg` (all three theme modes) | 12 px | 4.63 | 4.5 |

The audit found one shipped failure in `off`: the main-menu footer at `(0.45, 0.5, 0.58)` scored 4.12:1. It is now `FOOTER_COLOR` `(0.55, 0.61, 0.69)` at 5.90:1. Every other pair already passed, so `off` otherwise keeps the shipped look. Settings value/status accents now follow the colour mode (`menu_accent`), which is why that row moves; `off` still uses the shipped gold. A visual pass on target hardware remains manual evidence, not a headless contract.

`TEXT_FAINT` (search placeholders and disabled rows) is no longer excluded from the readable-text audit. It was ~3.9:1 on `SURFACE`; it now clears 4.5:1 on `SURFACE`, `SURFACE_ALT`, and `BG` in every theme variant (dark 5.08 / 4.64 / 5.51, light 5.66 / 4.63 / 5.01) while staying a visible step below `TEXT_MUTED` (1.38:1 dark, 1.30:1 light). Popup hints draw on `SURFACE_RAISED`, so they use `TEXT_MUTED` (5.79:1 dark, 5.29:1 light) instead of the faint tone.

### 4.2 UI theme and design tokens

The shared UI foundation is `godot/ui_theme.gd`, applied by the `UiTheme` autoload as the root Window theme. It defines three token sets over one component factory — the default dark dashboard, the light accessibility variant, and the high contrast maximum-contrast variant (docs/13 §7.1) — plus the 4–32 px spacing scale, 6/10/14 px radii, and the 11–28 px type scale. `mode()`/`set_mode("dark"|"light"|"high_contrast")` select the active set, `build()` follows it, `build_dark()`/`build_light()`/`build_high_contrast()` are explicit, and the autoload's `apply_mode()` rebuilds and reassigns the root theme live. The persisted choice is `[accessibility] ui_theme` in the active profile: the Settings **Theme** row previews live, **Save** persists it, and **Cancel** restores the opening mode. It is a fallback: per-control theme overrides, colour-mode remaps, and UI scale continue to win. Contrast is a headless contract: `scripts/smoke_ui_theme.sh` runs `godot/ui_theme_smoke.tscn` twice under isolated XDG directories and requires identical markers `UI_THEME status=ok checks=<n> tokens=1 chrome=1 deterministic=1 contrast=1 autoload=1 controls=1 overrides=1 light=1 high_contrast=1`. The scene pins every dark, light, and high contrast token, rebuilds each theme to prove determinism, asserts `text`/`text_muted`/`text_faint` clear 4.5:1 on `surface` and `bg` in every mode (`text_faint` also on `surface_alt`, staying ≥ 1.2:1 apart from `text_muted`; accent/focus clear the 3:1 large-text floor) and primary text clears AAA (7:1), checks the autoload's root theme, applies light and high contrast live and requires their styleboxes to differ from dark and from each other before restoring dark, and proves a control override still beats the theme. Panel chrome helpers (`panel_header_style`, `panel_body_style`, `row_style`, `section_label`, `close_button_style`, `apply_panel`) build on the same tokens and are covered by the same contract.

The HUD lives under a `CanvasLayer`, so it does not inherit the root theme. `world_placement.gd`, `time_controls.gd`, `minimap.gd`, and `minimap_legend.gd` resolve chrome through the mode-aware `UiTheme` accessors (`Design.surface()`, `Design.text()`, `Design.accent()`, …) and replay their semantic roles on the next HUD refresh after a live Dark/Light switch; no restart is needed. `scripts/smoke_hud_light.sh` runs `godot/hud_light_smoke.tscn` twice under isolated XDG directories and requires identical markers `HUD_LIGHT status=ok checks=362 hud=1 chips=1 time=1 minimap=1 toast=1 switch=1 hc=1 layout=1 contrast=1 readonly=1`: the dark HUD colours are pinned, the light and high contrast switches recolour the stats panel, compact summary card, icon-only rails/time/actions with their tooltips, details toggle, chips, buttons, toast/status lines, time cluster, F1 dashboard, and minimap frame with every surface required to differ, the #1269 column bound and #1272 chip/time clearance stay identical in every mode, the HUD/minimap audit rows clear AA in every theme mode, switching back restores the opening colours, and no store, checksum, or save changes.

The same replay applies to hand-styled surfaces outside the HUD refresh loop. `UiTheme.set_color_role()`/`set_style_role()` record a semantic role beside an override, and `UiTheme.replay_roles()` resolves them again from the active palette when the root theme changes. The main menu and Settings overlay, Build catalog modal, District overview, Placement preview, "First Settlement" campaign header, all sixteen F1 dashboard sub-panels, pause menu, controls reference, and mod manager use it; `scripts/smoke_light_mode.sh` runs `godot/light_mode_smoke.tscn` twice under isolated XDG directories and requires identical `LIGHT_MODE status=ok checks=<n> menu=1 settings=1 catalog=1 district=1 placement=1 campaign=1 panels=1 pause=1 controls=1 mods=1 light_start=1 switch=1 hc=1 contrast=1 restore=1` markers. The scene builds every surface in Dark, pins its dark tokens, previews Light and then High contrast through the Settings row path, requires every fixed surface to change in each mode and every text pair to clear AA, reopens the pause menu while Light is already active (the captured-constant regression), then restores Dark and requires the opening colours. The full three-mode theme matrix separately pins the dashboard shell, all sixteen F1 sub-panels, and the remaining key surfaces (`THEME_MATRIX status=ok modes=3 surfaces=30 checks=212 contrast=1`, `scripts/smoke_theme_matrix.sh`).

### 4.2.1 Focus-ring audit

`godot/focus_audit.gd` (`scripts/smoke_focus_audit.sh`) is the structural focus contract across 48 scenes and 673 focusable controls, including the newer standalone and F1 dashboard panels: production, season, age roadmap, service staffing, construction queue, events summary, budget/happiness/district budgets, zone mix, zone growth, demand, sections index, advisor, loans, maintenance, campaign, research, district policy, placement stats, minimap, standalone policy/settlement/blueprint/time-vote/server-status panels, the Wave 106 read-only content browser, the multiplayer recipe / road-width / building-move debug panels, and the existing 20 scenes. Besides explicit neighbour resolution and a closed `focus_next`/`focus_previous` ring with zero unreachable controls (`FOCUS_AUDIT status=ok scenes=48 controls=673 rings=1 orphans=0`), it walks Dark, Light, and High contrast and requires every focusable control to expose a visible non-zero focus style clearing the 3:1 non-text contrast floor against its own backdrop (stylebox, external focus-ring overlay, or custom-drawn indicator), rejects focusable controls under invisible or disabled containers, and checks standalone fixtures free every added node. The custom-drawn settlement screen intentionally has zero Godot `FOCUS_ALL` stops and the audit asserts that zero exactly rather than inventing a count. Focus-style fixes landed in the shared theme (slider focus rings), the panel role-replay surfaces (advisor rows/buttons, age roadmap rows/actions, loans buttons/inputs/rows, maintenance buttons, minimap controls, photo-mode actions) and the controls-help root ring; `UiTheme` slider focus rings and the policy editor's dark-surface focus fallback keep every mode above the contrast floor.

### UI motion

All UI transitions go through `godot/ui_motion.gd` (RefCounted, static). `duration()` is the single gate: it returns `0.0` when **Reduced motion** is On and otherwise clamps the request to 150 ms. `fade_in`, `fade_out`, and `slide_in` apply the final state in the calling frame with no Tween under reduced motion. `cancel()` kills a live tween and writes its target alpha (and resting position), so a control is never stranded at a partial fade; starting a second transition on the same control cancels the first.

New tween call sites must either live in `ui_motion.gd` or carry a `# reduced-motion: handled` annotation explaining the gate, and a file that uses `UiMotion` must preload it. `scripts/smoke_reduced_motion_audit.sh` enforces that convention across every shipped root script (smoke scripts are exempt), rejects `tween_property()` outside the helper, and re-checks the behaviour: On returns no Tween with the final alpha/resting position and snaps a Mayor camera recall, Off keeps the requested 120 ms under the 150 ms UI cap and the 250 ms camera cap. Marker: `REDUCED_MOTION_AUDIT status=ok checks=<n> files=<n> tween_sites=<n> handled=<n> instant=1 capped=1`.

| Surface | Helper | Span | Reduced motion |
|---|---|---|---|
| Pause menu open/close | `fade_in`/`fade_out` + `slide_in` | 120 ms open, 100 ms close | Instant; Resume is focused before the tween starts |
| Pause restart dialog | `fade_in` + `slide_in` | 100 ms | Instant; Cancel is focused before the tween starts |
| Quit-to-main-menu dialog | `fade_in` + `slide_in` | 100 ms | Instant; Cancel is focused before the tween starts |
| Save As dialog | `fade_in` + `slide_in` | 100 ms | Instant; the selected slot row is focused before the tween starts |
| Editor objective card | `fade_in`/`fade_out` | 120 ms open, 100 ms close | Instant; Dismiss is focused before the fade starts |
| Notification history | `fade_in` + `slide_in` | 100 ms | Instant; the newest entry is focused before the tween starts |
| Notification fly-to | `MayorCamera.ease_to_view` via `UiMotion.camera_duration` | 250 ms cap | Instant; the target pose is applied in the callback frame with no Tween |
| Campaign panel replay | `slide_in` | 120 ms | Instant (no slide, alpha 1.0) |
| Maintenance panel + Repair all confirm | `fade_in` | 100 ms | Instant; Cancel is focused before the tween starts |

The main menu itself is not animated, and benchmark camera routes remain measurement harnesses. New animation must opt in through `UiMotion`; `REDUCED_MOTION_UI status=ok checks=66 pause=1 dialog=1 campaign=1 instant=1 focus=1` (`scripts/smoke_reduced_motion_ui.sh`) runs the same four surfaces with the setting On and Off. The quit-to-main-menu confirmation uses the same dialog span and is covered by `QUIT_CONFIRM ... instant=1`.

### Developer performance HUD

`F3` toggles an opt-in developer overlay (`godot/perf_hud.gd`). It sits top-left and has two pages: **Basic** shows FPS and frame avg/max over the last second, process RSS, draw calls, visible chunks, simulated day/tick, and agents while the F4 movement layer draws them; **Detail** (`Ctrl+F3` while the overlay is on) adds read-only renderer (draw calls, primitives, objects), frame breakdown (FPS, process, physics), world (chunks loaded, queued), city (placements, materialized citizens, construction sites), and memory (static, video). A metric the shell or the drawing device cannot supply shows `—`, never `0`. It refreshes at most four times per second. Labels are built once; between refreshes the frame path only samples numbers and never writes text. The overlay is **off by default**, never accepts pointer input or focus (`MOUSE_FILTER_IGNORE` / `FOCUS_NONE`), and remembers the toggle per profile (`user://perf_hud.cfg`, or `user://profiles/<id>/perf_hud.cfg` for a named profile). `--perf-hud` forces it on for one run without writing that preference.

**Screen readers:** while off, the root and every label are hidden, so the overlay is absent from the accessibility tree. Turning it on reveals a single polite status region that announces “Performance HUD shown.” once; the changing values are ordinary labels outside any live region, so they are not re-announced every tick. Hiding it clears the status text and returns the live region to `off`. `PERF_HUD status=ok checks=<n> toggle=1 persist=1 throttle=1 noninteractive=1 bench=1` and `PERF_HUD_DETAIL status=ok checks=<n> page=1 cycle=1 render=1 world=1 city=1 dash=1 i18n=1` (`scripts/smoke_perf_hud.sh`) pin hidden-by-default, F3 toggle, the Basic/Detail cycle and its `—` fallbacks, reload persistence, the 4 Hz throttle, non-interactivity, the once-per-enable announcement, and an unchanged deterministic render checksum while off. This is a developer convenience readout, not benchmark evidence ([[15 - Benchmarks]]).

A deterministic headless guard (`scripts/smoke_ui_perf.sh`, `UI_PERF status=ok checks=<n> closed=1 throttle=1 stable=1 render=1 pad=1 i18n=1`) covers the per-second UI panels and overlays around that overlay: it pumps `world_placement.tscn` in fixed 0.5 s steps (no wall-clock timings), confirms the events refresh stays at ≤ 1/s both closed and open, leaves placement/road/construction/economy/population checksums unchanged, restores deterministic off-state marker/layer signatures for the service coverage, demand hint, and utility line overlays, keeps the terrain render checksum stable while overlays are off, relays the pad pause menu through `gamepad_action`, and checks EN/DE on the events title. Existing HUD cadence feeds stay unconditional (`docs/100` B-64).

### Photo mode

Photo mode is a **view-only** state for taking screenshots. It hides the HUD and freezes the simulation clock exactly like a pause (D-021 pause semantics: the simulation stops, there is no auto-resume, and leaving is an explicit action). It does **not** pause the scene tree: the camera keeps its own `_process`, so orbit, pan, and zoom stay live while every build/edit path is refused.

| Control | Action |
|---|---|
| `P` (world, dashboard closed) | Enter photo mode. With the F1 dashboard open, `P` stays the policy-create chord; `Shift+P` stays remove. |
| `P`, `Esc`, pad **L3** (left-stick click) | Leave photo mode |
| `F12` (in photo mode) | Save a screenshot to `user://screenshots/<city>-<day>-<tick>-<YYYYMMDD>-<HHMMSS>.png` and show a toast naming the file |
| `L`, pad **Y** (in photo mode) | Open or close the photo gallery |
| `Z` / `X`, pad **LB** / **RB** (in photo mode) | Scrub the photo-only time of day one hour per press, wrapping around midnight |
| `Tab` / `Shift+Tab`, `Left` / `Right` (ring focused) | Move focus between the photo-mode **Copy** and **Export TSV** actions |
| `Ctrl+C`, `Enter` / `Space`, pad **A** | Copy the modeled photo-mode settings TSV; activate the focused action (the first pad **A** enters the ring) |
| `F12` (outside photo mode) | Unchanged: opens the controls reference |

`<city>` is the active save's file stem, lowercased and slugged to `[a-z0-9-]` (bounded at 32 characters, `city` when unnamed). `<day>` and `<tick>` come from the same simulated clock the performance HUD shows and are frozen for the duration of the mode; the timestamp is the wall clock, and `PhotoMode.free_path` appends `-2`, `-3`, … when a name is already taken, so **a capture never replaces an existing photo** (two shots of one tick are two files). The PNG is written as a temp file and renamed; a failed write reports an error toast and leaves no partial `.png`. A headless run cannot read the framebuffer, so it writes a small solid image (the same fallback the save-preview path uses) so the contract still leaves nonzero bytes. Screenshots are local files only: they never require a network, are never read by the renderer, and are excluded from benchmark checksums. A `Photos · N` counter shows the session capture count while the mode is active; it is hidden for every capture, like the hint.

Entry and exit each announce **once** through a 1×1 zero-alpha polite live region (''Photo mode on'' / ''Photo mode off''); the hint is a plain, non-focusable label, not a live region, so it is never re-read. The bottom-centre hint `Photo mode · P to exit · L gallery` appears for 3 s and then fades through `UiMotion` (instant under **Reduced motion**); no other animation is introduced. The hint, the counter, and the screenshot toast are hidden for the captured frame, so none can appear in a screenshot. Exiting restores the exact pre-entry visibility of every HUD surface — including one the player had deliberately hidden — the developer HUD's saved on/off preference, the 3D ghost/selection/outline overlays, and the remembered simulation rate. `PHOTO_MODE status=ok checks=15 hide=1 freeze=1 camera=1 edit=1 shot=1 restore=1 pad=1` (`scripts/smoke_photo_mode.sh`) runs the live world scene and asserts all of the above, including that the deterministic render checksum is unchanged while the mode is off. A recorded physical-controller and GPU screenshot pass remain manual evidence.

`Z` / `X` (pad **LB** / **RB**) scrub the photo-only time of day in one-hour steps around the 24-hour clock, wrapping midnight, and a static readout `Time · HH:MM · Z/X or LB/RB scrub` (EN/DE, own polite live region and bounded screen-reader name/description) stays above the lens caption while the mode is active. The scrub stages only the `day_night.gd` presentation clock: the sun/moon angle and colour, ambient energy/colour, and the procedural sky gradient (dawn warm pink, day blue, dusk warm orange, night dark blue with its ambient floor) follow the readout, while the D-021 simulation clock, save data, and placement/construction/population checksums stay untouched. It is independent of `[gameplay] day_night`: with the setting Off, entering photo mode starts from pinned noon, scrubbing still previews other times for photos, and exiting restores pinned noon and the Off setting; with it On, exit restores the live simulated time. The readout is static (no Reduced-motion branch), is hidden for every capture like the filter/lens captions, and the override is cleared on exit, scene/save reload, and tree cleanup. `PHOTO_TIME status=ok checks=11 day=1 night=1 readonly=1 restore=1 capture=1 i18n=1 pad=1` (`scripts/smoke_photo_mode.sh`) pins wrap, sky colour/sun changes, the ambient floor, unchanged clock/save checksums, Off-setting behavior, restart, capture hiding, EN/DE labels and the pseudo-locale bound, pad scrub, and gallery modal consumption.

The overlay also carries a focusable **Copy** / **Export TSV** pair for the modeled photo-mode settings, with a bounded status line above it (bottom-left, next to the bottom-centre captions). The ring is `Copy → Export → Copy`: `Tab`/`Shift+Tab` and `Left`/`Right` (only while the pair owns focus) wrap inside it, `Enter`/`Space`/pad **A** activate the focused action (the first pad **A** enters the ring without activating), and `Ctrl+C` copies while the mode owns input. Both actions are visible, enabled, and focusable only while the mode is active and the overlay is shown; they are hidden for every capture, and neither ever changes the camera, filter, time, capture counter, save, or a screenshot. Copy records the exact TSV in the clipboard seam (a headless run reports the unavailable clipboard honestly while still recording the text), and Export writes the same bytes atomically through a `.tmp` sibling plus rename to `user://exports/photo_mode.tsv` (injectable directory and 1,024-row / 1 MiB caps). The fixed row order is mode, simulation speed, filter, filter index, field of view, tilt, time of day, photos taken, last photo, announcements, hint, and environment guard; the localized six-column header is Field, Label, Value, Default, State, Missing, and absent values render `—` with an explicit localized Missing reason (never a fabricated value). TSV cells quote tabs/newlines/carriage returns/quotes and double backslashes, with LF endings and a deterministic trailing newline. Closed, hidden, empty, oversize, and IO-failure paths refuse with bounded localized status/live copy and never clobber the final file. EN/DE keys live under `base.ui.photo.export.*`; the dedicated contract is `PHOTO_MODE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_photo_mode_export.sh`, run twice for identical markers).

#### Photo gallery

`L` (or pad **Y**) opens a read-only gallery over `user://screenshots/`: the newest 24 PNGs, newest first by the filename stamp and then the `-N` collision counter, as a six-column grid of focusable thumbnails. It is its own `CanvasLayer` above the photo HUD and below the pause overlay, and it never writes, renames, or deletes anything except the photo or listed gallery entries the player confirms.

| Control | Action |
|---|---|
| `Up`/`Down`/`Left`/`Right`, D-pad | Move the selection (row steps are six thumbnails) |
| `Enter`, pad **A** | Preview the selected photo full-frame; again closes the preview |
| `Left`/`Right`, D-pad left/right, pad **LB**/**RB** (preview) | Move to the previous/next visible photo without closing the preview; wraps at both ends |
| `Home`/`End` (preview) | Jump to the first/last visible photo (clamped) |
| `Delete`, pad **X** (grid or preview) | Ask to delete the selected/previewed photo (the confirmation starts on **Cancel**); confirming a preview keeps the preview on the adjacent neighbor, or closes it when the list becomes empty |
| `Tab`/`Shift+Tab`, Up (grid top row) | Cycle the focus ring: selected thumbnail → Sort → **Copy path** → **Copy metadata** → **Export TSV** → **Delete all** → grid; pad Up from the top row walks Sort → Copy path → Copy metadata → Export TSV → Delete all → Sort, Down returns to the grid, Left/Right step the ring from the action buttons, and Sort keeps its order cycling |
| **Copy path** button, `Enter`/Space/A, pad **A**, `Ctrl+C` | Copy the selected photo's exact absolute OS filesystem path (`ProjectSettings.globalize_path(selected_path())`, no quotes or trailing newline) to the clipboard; the action is visible, enabled, and focusable only while the gallery is open on a readable selected entry (hidden/disabled with a valid focus fallback otherwise). `Ctrl+C` is consumed only while the gallery owns input and also copies the active preview photo's path (the slideshow keeps the grid selection synced) without closing the preview |
| **Copy metadata** button, `Enter`/Space/A, pad **A** | Copy deterministic TSV metadata for every modeled gallery photo (stable path/name order, independent of sort/selection/slideshow/preview) to the clipboard through the headless/injectable seam; visible/enabled/focusable while open on a non-empty gallery, hidden/disabled with focus fallback otherwise |
| **Export TSV** button, `Enter`/Space/A, pad **A** | Write the same deterministic TSV atomically to `user://exports/photo_gallery.tsv` via `.tmp` + rename (injectable directory, 1,024-row / 1 MiB caps); closed, hidden, empty, unavailable, oversize, and directory/IO failures refuse with bounded localized status/live copy and never mutate photos, cache, saves, or checksums |
| **Delete all** button, `Enter`/Space/A, pad **A** | Ask with a Cancel-default confirmation to delete every currently listed readable photo; Cancel/Esc/pad B restores focus to **Delete all** without touching files, and empty/missing folders refuse with a localized status and no dialog |
| `Left`/`Right`, `Tab` (confirmation only) | Move between Cancel and Delete/Delete all |
| `Esc`, pad **B** | Close the preview, then the gallery; `L` / pad **Y** closes the gallery directly |
| `P`, pad **L3** | Still leaves photo mode and closes the gallery with it |

Preview slideshow moves update the preview texture, filename caption, polite `Preview: {name}` live announcement, synced grid selection, and the localized preview hint with bounded screen-reader name/description; unreadable neighbors are skipped and pruned on refresh, while cached thumbnails are reused. `F12`, `G`, `Z`, and `X` (plus pad **LB**/**RB** on the grid or during preview navigation) are consumed while the gallery is open, so a capture or time scrub can never act behind the overlay. A folder that does not exist and a folder with no photos both read as zero photos with a localized empty line; a corrupt PNG is counted and skipped instead of listed or previewed, so a half-written file never shows a broken thumbnail. Deleting removes exactly that PNG, and a failed removal reports it and leaves the row in place. **Copy path** is a focusable action in the gallery action bar between Sort and Copy metadata with the documented ring order `grid → Sort → Copy path → Copy metadata → Export TSV → Delete all → grid`; it is visible, enabled, and focusable only while the gallery is open on a readable selected entry, and is hidden/disabled with a valid grid/root focus fallback when closed, empty, unavailable, or the selected file vanished. Activating it (click, `Enter`/Space/A, pad **A**, or `Ctrl+C` while the gallery owns input) copies the selected photo's exact absolute OS filesystem path `ProjectSettings.globalize_path(selected_path())` (no quotes or trailing newline) to `DisplayServer.clipboard_set`; it never writes, renames, or deletes any file and never includes folder traversal or paths outside the gallery root. The headless clipboard seam reports the unavailable outcome honestly through localized bounded status/live copy (`Clipboard unavailable; path for {name} recorded`) while still recording the exact copied text, request count, and result; a test-only injectable writer (`set_clipboard_writer`) covers clipboard success and refusal, and EN/DE `base.ui.photo.gallery.*` copy, placeholders, bounded ≤120-character names/live text and ≤240-character descriptions after pseudo expansion stay complete. `Ctrl+C` is consumed only while the gallery is open and never leaks to world or panel actions; it still copies the active preview photo's exact path because the slideshow keeps the grid selection synced, while `Enter`/A in a preview still closes the preview. The action row mirrors correctly through the existing `UiDirection` root, and the gallery remains read-only across the whole flow (no save, world, simulation, cache, or photo-file mutation). The dedicated contract is `PHOTO_COPY_PATH status=ok checks=<n> copy=1 path=1 preview=1 empty=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_photo_copy_path.sh`), run twice for identical markers; the existing `PHOTO_GALLERY`, `PHOTO_GALLERY_SORT`, `PHOTO_GALLERY_DELETE_ALL`, `PHOTO_GALLERY_CACHE`, and `PHOTO_GALLERY_SLIDESHOW` contracts stay green. **Copy metadata** and **Export TSV** are focusable read-only actions beside Copy path in the same action bar/ring. Copy records the exact deterministic TSV in the existing headless/injectable clipboard seam (reporting unavailable honestly while still recording the text); Export writes the same bytes atomically through a `.tmp` sibling plus rename to `user://exports/photo_gallery.tsv` with injectable directory and limits. The export always covers every modeled gallery photo in stable path/name identity order, independent of the active Newest/Oldest/Name sort, grid selection, open slideshow, and preview state. It emits two localized summary comment rows (`Photo gallery — N photos · N available` and `Missing values: N`), a fixed seven-column header (Index, Name, Path, Size (bytes), Availability, Missing, Reason), and standard double-quote TSV escaping for tabs/newlines/carriage returns/quotes with LF endings and a trailing newline. Absent or invalid modeled fields render `—` with explicit localized Missing reasons (name/path/size/availability/file unavailable) and a Yes/No Missing flag; no values are fabricated and no wall-clock or non-deterministic fields are exported. Closed, hidden, empty, unavailable, oversize (1,024-row / 1 MiB caps), directory-target, mkdir/open/write/rename failures refuse with bounded localized status/live copy and never clobber the final file, cleaning the temporary sibling; focus/pad/click/Enter/Space/A activation and the `grid → Sort → Copy path → Copy metadata → Export TSV → Delete all → grid` ring are routed through the world, with `Ctrl+C` still preserving Copy path and `Ctrl+Shift+C` left unclaimed. EN/DE `base.ui.photo.gallery.*` keys keep placeholder parity, bounded ≤120-character names/live status and ≤240-character descriptions under pseudo expansion, and RTL mirroring; photos, cache, saves, world checksums, and simulation stores stay unchanged. The dedicated contract is `PHOTO_METADATA_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_photo_metadata_export.sh`), run twice for identical markers. **Delete all** is a focusable action in the gallery action bar/ring, enabled only when the screened list has readable entries; it opens the same Cancel-default confirmation with a localized title, count text, and **Delete all** action label, and empty or missing/unavailable folders refuse with a localized status and never open a confirmation. Confirming deletes only the currently listed readable PNG entries inside the gallery's `user://` directory (corrupt/unreadable files, nested folders, and files outside the root are never touched), ignores entries that vanished before confirmation, deterministically continues through partial failures, and reports removed/failed/total counts while keeping failed files and entries in place. Successful paths invalidate their cached textures and clear the preview model, then the list, cache, empty state, summary, status line, and focus are rebuilt from a fresh scan with no stale references. `PHOTO_GALLERY_DELETE_ALL status=ok checks=<n> button=1 confirm=1 cancel=1 pad=1 empty=1 full=1 partial=1 missing=1 safety=1 cache=1 focus=1 i18n=1` (`scripts/smoke_photo_delete_all.sh`) covers the action, ring order, Cancel/Esc/pad B focus restore, empty/unavailable refusal, full delete/empty state/cache invalidation, sabotaged-entry and read-only partial failures, missing-file safety, nested/outside-root safety, and bounded EN/DE keys. Browsing, slideshow navigation, and deleting touch no world, save, or simulation store: the placement, construction, and population checksums are unchanged across the whole flow. EN/DE names, hints, preview controls, empty text, confirmation, delete-all copy, and a zero-alpha polite live region are covered by `PHOTO_GALLERY status=ok checks=12 capture=1 list=1 nav=1 delete=1 cancel=1 corrupt=1 pad=1 i18n=1` in the same `scripts/smoke_photo_mode.sh` run. A recorded screen-reader and physical-controller pass remain manual evidence. Thumbnails come from a two-level bounded cache keyed by photo path, modification time, file size, and load settings (`v1:png:224x126:bilinear`, decoding full-resolution captures to at most 224×126 for the 112×63 grid). L1 is the in-memory LRU capped at 24 entries and 8 MiB of approximate pixel data with an explicit oldest-use eviction order. L2 is a persistent encoded-PNG store under `user://photo_thumb_cache/<sha256(folder)>/` (never inside the photo folder), capped at 96 entries and 16 MiB with deterministic oldest-write-first eviction and a filename tie-break; a corrupt, oversized, or unreadable L2 file is counted, removed, and replaced by a fresh decode, and a failed L2 read or write just falls back to a decode without crashing. Reopening or refreshing a 24-photo grid reuses all 24 cached textures with zero new decodes, and a fresh gallery session (the next open or app launch) loads every unchanged thumbnail from L2 with zero decodes too; a changed mtime, replaced size, rename/deletion, or folder disappearance invalidates only the stale entries, and corrupt files are never cached. `clear_disk_cache()` safely removes the L2 folder's files, and `clear_all_thumbnails()` removes every folder's shard. A sweep on cache initialization keeps the whole store within its global budget (8 shards / 32 MiB default): a shard whose recorded source folder vanished is pruned, corrupt/unreadable shard files are removed and counted, and files are evicted oldest-write-first across shards (shard name then filename tie-break) until the global shard and byte ceilings hold; under the cap nothing needed by an existing photo is deleted, and the same file set always evicts the same victims. No save, world, or simulation store is touched. `PHOTO_GALLERY_CACHE status=ok checks=<n> grid24=1 reopen=1 bound=1 mtime=1 size=1 delete=1 corrupt=1 missing=1 access=1 hits=<n> decodes=<n> entries=<n> limit=<n> bytes=<n> limit_bytes=<n>` and `PHOTO_THUMB_CACHE status=ok checks=<n> hit=1 miss=1 invalidate=1 corrupt=1 evict=1 delete=1 bounded=1 readonly=1 sweep=1 global=1` (`scripts/smoke_photo_gallery.sh`, `scripts/smoke_photo_thumb_cache.sh`) and `PHOTO_GALLERY_SLIDESHOW status=ok checks=<n> next=1 prev=1 first=1 last=1 sync=1 a11y=1 pad=1 i18n=1` (`scripts/smoke_photo_gallery.sh`) cover the cache and slideshow contracts alongside the unchanged `PHOTO_GALLERY` marker in `scripts/smoke_photo_mode.sh`.

## 5. Keybind conflicts

`godot/keybind_conflicts.gd` is the single source of truth for every action
that owns a key or pad button. The catalog groups actions as **camera**,
**build**, **editor**, **UI**, **system**, **world**, **photo**, and
**gamepad**, and it covers the rebindable rows plus the fixed shortcuts a
captured key or button could otherwise shadow:

| Group | Actions |
|---|---|
| Camera | Forward/Back/Left/Right, Camera preset 1–2, Store/Recall camera view 1–4 (`Ctrl+1–4` / `Shift+1–4`, pad D-pad) |
| Build | Build, Rotate, Delete, Snap |
| Editor | Undo (`Ctrl+Z`), Redo (`Ctrl+Y`), Brush (`X`), Door (`E`), Door options (`Y`), Language (`L`), Line tool (`Shift+L`), Mirror (`M` / `Shift+M`), Room overlay (`R`), Grid (`G`), Structure (`H`) |
| UI | Accept (`Enter`, pad A), Cancel (`Esc`, pad B), Focus up/down/left/right (arrows, D-pad) |
| System | Controls help (`F12`, `Shift+/`), Save (`F5`), Load (`F9`) |
| World | Tools and overlays from `world_placement.gd`: Move (`Shift+M`), Stamp (`Shift+B`), Utility lines (`Shift+U`), Upgrade (`Shift+G`), Terraform (`Shift+T`), land value overlay (`Shift+V`), bus stop markers (`Ctrl+M`/pad MISC1), stalled-site cycle (`Ctrl+H`/pad MISC2), road/lot/zone/bulldoze/terrain (`G`, `H`, `O`, `Shift+O`, `X`, `Ctrl+X`, `Z`, `Ctrl+Z`), trades (`C`, `I`, `U`, `K`, `B`, `T`, `L`, `Y`, `N`, `Shift+N`, `V`), demand/coverage (`F`, `Shift+F`), heatmap (`F7` / `Shift+F7`), overlays (`F4`, `F6`, `F8`, `Shift+F3`, `M`), panels (`F1`, `F2`, `F3`, `Ctrl+F3`, `F10`, `F11`), dashboard sections index (`Home` while the dashboard is open), photo mode entry (`P`), events/table/catalog/research (`Ctrl+E`, `Ctrl+T`, `Ctrl+B`, `Ctrl+R`), time (`time_pause`/`time_1x`/`time_2x`/`time_4x`, rebindable with defaults `Space`, `1`, `2`, `4`), zones (`1`–`4`, `0`), and dashboard policy/settlement chords (`P`/`Shift+P`, `J`, `[`, `]`, `,`, `.`, `PageUp`/`PageDown`, `Shift+R`, `Shift+T`, `Shift+M`, `Shift+C`, `Shift+Y`, `Shift+X`, `Shift+I`, `Shift+Delete`) |
| Gamepad | Rebindable `[pad_actions]` rows: `pad_build` (A, world/editor), `pad_rotate` (X, world), `pad_delete` (MISC5, world/editor), `pad_snap` (RB, editor), `pad_library` (Y, world), `pad_detail` (RB, world), `pad_guide` (R3, world), `pad_time_focus` (Back, world), `pad_save` (Start, world); fixed pad slots on World/Photo/UI actions (LB/RB, D-pad, L3, MISC1–4) are catalogued so captures refuse them |
| Photo | While photo mode is active: filter (`G`), lens FOV (`[`/`]`), tilt (`,`/`.`), gallery (`L`), screenshot (`F12`), exit (`P`/`Esc`, pad **L3**) |

Photo mode is a fixed world shortcut: `P` (outside the dashboard) toggles it, `Esc` or pad **L3** leaves it, and inside it `F12` captures a screenshot, `G` cycles filters, `[`/`]` and `,`/`.` (pad D-pad) set the lens, and `Z`/`X` (pad **LB**/**RB**) scrub the photo-only time of day. None of these are rebindable, and the catalog does not own them, so a captured movement/build key cannot shadow them.

A **conflict** is two different actions resolving to the same keycode with the
same modifiers, or the same pad button with the same chord modifier, **inside
a shared context**. Contexts are sets:

| Context | What runs there |
|---|---|
| `menu` | The front-end shell, Settings, pause, modals, and their focus navigation |
| `world` | The placement scene: Mayor camera, build loop, world tools, overlays, dashboard, camera views |
| `editor` | The blueprint editor: camera plus voxel tools |
| `photo` | Active photo mode: filter, lens FOV/tilt, gallery, screenshot, exit |

Contexts never run at the same time, so a menu-only `Enter` (`ui_accept`) and
the world/editor `Enter` (`build`) are not a conflict, and the arrow scheme's
`Up` (`forward`, world/editor) does not collide with menu focus (`ui_up`).
Conversely, a world `R` (`rotate`) and an editor `R` (room overlay) are fine
because those contexts are disjoint, while `Ctrl+1` (store view) and `Shift+1`
(recall view) differ by modifier.

Shares that the shipped code makes on purpose are listed one pair at a time in
`ALLOWED_PAIRS`; there are no blanket rules. Shipped shares are the camera-view
D-pad (`camera_view_store_N` / `camera_view_recall_N`, distinguished by `LB`
store vs `RB` recall), the F1/F2 preset placeholders (`camera_preset_1` /
`dashboard`, `camera_preset_2` / `citizen_panel`), dashboard-gated chords
(`photo_mode` / `policy_create` on `P`, `building_move` /
`settlement_member_role` on `Shift+M`, `terraform` / `settlement_tax` on
`Shift+T`), and time/zone shares (`time_1x` / `zone_residential` on `1`,
`time_2x` / `zone_commercial` on `2`, `time_4x` / `zone_park` on `4`), and the
gamepad `pad_detail` / `heatmap_metric` share on `RB` in the world (while the
heatmap is open RB cycles its metric; the detail focus owns the same button
otherwise). `snap` models the editor chord too: its default `G` requires `Shift`,
while any other captured key is plain, so the editor grid's plain `G` does not
collide. Editor-only `pad_snap` and world-only `pad_detail` never conflict
because their contexts are disjoint.

Behavior:

- **Capture refuses and names.** Assigning a key that another action owns in a
  shared context does not change the binding. The Settings status line reads
  “That key is already used for another action (Rotate).” and capture stays
  active so the player can try another key. Reserved keys (Esc, Tab, Enter,
  F1–F12) keep their existing “reserved” message. The gamepad capture follows
  the same rules with buttons: B/Esc cancels, stick motion never binds, and a
  button owned by another action in an overlapping context or reserved for B,
  D-pad, L3, or Guide is refused with the owning action named.
- **Saved conflicts surface.** On open (and after any capture or reset) the
  panel recomputes the catalog. A **Keybind conflicts (N)** row appears when a
  saved file contains a collision; opening it lists “Forward conflicts with
  Build” rows, and each **Reset Forward** button restores only the offending
  action (the side that differs from its shipped default) and clears the row.
- **Sort is focusable and shared.** Opening the list shows a **Sort: Default**
  row above the conflict rows; it joins the ring after Copy/Export and before
  the Reset rows. Activating it (Enter/Space/A or click) cycles
  Default → Action → Binding → Kind → Default. Default keeps the exact scan
  order (slot, catalog order, action id). Action sorts by the two action ids,
  Binding by the semantic slot (keyboard before gamepad, modifier, numeric
  code), and Kind groups keyboard before gamepad then by action. Every mode
  ends on action id and slot key, so ties never depend on dictionary or input
  order. The displayed Reset rows and the shared `conflict_rows()` model used
  by any Copy/Export action follow the same order. The mode is session-only:
  closing resets Default and no profile, binding, save, or checksum is
  written. Profile is not a mode because the list always models the active
  profile.
- **Startup stays non-blocking.** At boot the menu prints one deterministic
  line in headless runs: `KEYBIND_CONFLICTS status=ok conflicts=0`, or
  `status=warn conflicts=N` when a saved file conflicts. It never quits, never
  blocks the menu, and the Settings row is the only additional affordance.
- **Copy / Export TSV.** Opening the list reveals a read-only **Copy** /
  **Export TSV** pair between the **Keybind conflicts (N)** toggle and the
  Sort row. Both export the whole catalog conflict scan, not just the
  rows on screen: one row per conflict, in the list's active sort order
  (Default is the catalog's deterministic slot-then-action order), with nine
  localized columns (`Profile`, `Action`,
  `Label`, `Binding`, `Conflicts with`, `Conflicting action`, `Contexts`,
  `Kind`, `Missing`). Action labels come from the same catalog; the binding is
  the shared key or pad button with its modifier prefix; `Kind` is Key or
  Gamepad; and an absent action, label, binding, kind, or shared context
  renders `—` with an explicit Missing reason. The table follows the active
  sort (Default keeps catalog order) and is otherwise independent of the
  list's selection, scroll, active search, focus, and locale UI state, and it
  never reads or writes a binding or profile. It starts with localized summary
  lines (`# Keybind conflicts — <profile> · <rows> rows · <missing> missing`
  and `# Missing values: <n>`), uses LF endings and a trailing newline, and
  quotes fields containing tabs, newlines, carriage returns, or quotes while
  doubling backslashes. Copy records the exact text and reports the unavailable
  clipboard honestly on headless; Export writes only the atomic
  `user://exports/keybind_conflicts.tsv` (injectable directory/bounds) through
  a `.tmp` sibling plus rename with 1,024-row / 1 MiB caps. Closed, hidden,
  empty, unavailable, oversize, and IO-failure paths refuse with localized
  bounded status/live/a11y text and never create or clobber the export. The
  pair joins the Settings ring (Left/Right switches, Enter/Space/A/click
  activates, `Ctrl+C` copies while the pair owns focus), stays EN/DE/pseudo
  bounded, and is hidden again when the list closes or the catalog is clean.

Headless contract: `scripts/smoke_keybind_conflicts.sh` runs with the isolated
`--profile keybind_conflicts_smoke` profile and prints
`KEYBIND_CONFLICTS status=ok checks=666 detect=1 refuse=1 list=1 reset=1
context=1 pad=1 boot=1`. It asserts catalog completeness including every fixed
world/photo/gamepad action (ID, context, group, slot, EN/DE labels that
differ), the four rebindable time actions, the nine rebindable `pad_*` rows
and their default conflict-free mapping, a saved duplicate
(Build on `Up` under the arrow scheme), the row and its single reset, a refused
UI assignment that names Rotate, menu/world/editor/photo context separation, pad
duplicate detection, the allowed pairs, that `base.ui.help.tools` names the new
chords in EN/DE, and the boot line.

`scripts/smoke_keybind_conflicts_export.sh` runs
`godot/keybind_conflicts_export_smoke.tscn` twice under isolated
`XDG_DATA_HOME` directories with `--profile keybind_conflicts_export_smoke` and
requires identical markers
`KEYBIND_CONFLICTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1
escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` plus
`KEYBIND_CONFLICTS_EXPORT_SMOKE OK ...`. It covers the full conflict table in
catalog order, dictionary-order independence, `—` + Missing reasons, TSV
escaping, selection/scroll/search independence, headless and injected
clipboard copy, atomic capped export with overwrite/directory/IO refusals, the
focus/pad/Ctrl+C pair routing, EN/DE plus pseudo bounds, and unchanged
bindings, settings file, and profile directory.
The conflict sort contract is `KEYBIND_CONFLICTS_SORT status=ok checks=<n>
default=1 action=1 binding=1 kind=1 cycle=1 display=1 export=1 focus=1 i18n=1
readonly=1` (`scripts/smoke_keybind_conflicts_sort.sh`, isolated
`--profile keybind_conflicts_sort_smoke`). It drives the real Settings panel
with a deterministic binding set covering key, world, and pad conflicts and
proves the exact per-mode orders, reversal determinism, the focusable Sort row
and its focus-ring neighbors, displayed-row/shared-model agreement, EN/DE
indicators with bounded pseudo-safe a11y copy, the session reset on close, and
unchanged live bindings.

## 6. What is not shipped yet

- Movement supports WASD/arrow schemes plus custom per-action capture. Build, Rotate, Delete, Snap, two camera preset slots, and the four D-021 time controls (`time_pause`, `time_1x`, `time_2x`, `time_4x`; defaults Space/1/2/4) are rebindable from **Rebind actions**; the presets persist but have no camera handler yet. Non-movement gamepad buttons (`pad_build`, `pad_rotate`, `pad_delete`, `pad_snap`, `pad_library`, `pad_detail`, `pad_guide`, `pad_time_focus`, `pad_save`) are rebindable from **Rebind gamepad buttons** under `[pad_actions]` in the same file; the world and editor read them live. Menu/modal keys, debug F-keys, reserved B/D-pad/L3, and world/tool/overlay/dashboard/photo/save hotkeys are catalogue rows so captures can surface and refuse/name collisions; time/zone and pad_detail/heatmap_metric default shares remain explicit allowed pairs.
- The server-mode time cluster is a complete host contract (read-only non-admin, vote affordance, admin `time_control` signals), but the shipped multiplayer debug client is a short-lived deterministic exchange and does not mount the cluster yet. Its opt-in `--time-vote` path drives real `time_vote` commands through the developer panel and reads `snapshot.paused` (`scripts/smoke_mp_time_vote.sh`). A long-lived multiplayer gameplay client still needs to attach `time_controls.gd` and feed it `snapshot.paused`, the online roster, and `time_vote_status`.
- Color mode offers Off, High contrast, Protanopia, Deuteranopia, and Tritanopia. `off` keeps every shipped color exactly, so existing contracts do not move; the other modes remap the five semantic roles, the editor accent/ghost/selection colors, and the procedural voxel texture-array tiles that render the 3D volume. Live preview, Cancel restore, and Reset-to-Off follow the other settings (`MENU_COLOR_MODE status=ok checks=19 mode=1 cancel=1`).
- Autosave is Off/30 s/5 min/15 min (`MENU_AUTOSAVE status=ok checks=16`); `Off` disables the periodic write for the current and next world load, a cadence change hot-swaps the running timer without an immediate save (`AUTOSAVE_HOTSWAP status=ok checks=10`), and manual saves always work.
- Reduced motion now covers the eased camera surfaces (campaign intro dolly and settlement-follow weight) and every UI transition that exists: pause open/close, the Save As dialog, the pause restart dialog, the quit-to-main-menu confirmation, and the campaign-panel replay reveal go through `UiMotion`, which is instant when the setting is On (`REDUCED_MOTION_UI status=ok checks=66 ...`; `QUIT_CONFIRM ... instant=1`). The main menu itself is not animated, and benchmark camera routes are measurement harnesses and stay deterministic. A visual pass on target hardware remains.
- Still open: authored voxel tiles (the current tiles are procedural and average back to the palette colour). UI scale covers basic text size.
- No full platform screen-reader pass; only the headless a11y contracts above.
- Settings files are per profile (`--profile` / `TOWNSMITH_PROFILE` or the main-menu **Profile** picker's `user://profile.cfg`), including the per-profile `advisor_history.cfg`. The picker switches only local settings profiles; saves, slots, and the crash-report wrapper still use their existing global paths, and explicit CLI/env overrides lock the picker for that launch.
- The 150% layout contract also runs a pseudo long-text pass, so a translated
  string that grows past the 120-character bound fails the contract instead of
  silently clipping (`LAYOUT_150 ... en=ok de=ok pseudo=ok`).
- Right-to-left is groundwork only: `LanguagePacks.direction()` and the menu
  root/overlay mirroring are covered by `RTL_LAYOUT ... dir=1 mirror=1
  fallback=1 pseudo=1`. World HUD/dashboard mirroring is covered by
  `RTL_WORLD_HUD status=ok checks=339 hud=1 dashboard=1 chips=1 toast=1
  panel=1 switch=1 pad=1 layout=1 readonly=1 i18n=1`
  (`scripts/smoke_rtl_world_hud.sh`): the HUD panel, dashboard, bottom
  clusters/chips, minimap, save/time controls, toast, world modals, pause
  overlay, and overlay legends mirror and restore EN through
  `WorldI18n.locale_changed` and `UiDirection`, with numeric runs intact,
  Latin fallback, keyboard/pad/click hit-testing, photo hide/restore, and
  unchanged store/save checksums. The sixteen newer F1 dashboard sub-panels
  are covered by `RTL_PANELS status=ok checks=4915 panels=16 rtl=1 en=1
  layout=1 data=1 focus=1 pad=1 theme=1 restore=1 i18n=1 readonly=1`
  (`scripts/smoke_rtl_panels.sh`): mirrored rows/headers/actions/filters/
  sorts/details/confirms, explicit LTR numeric/data rows and search/amount
  inputs, direction-aware Left/Right pad/focus cycles, light/dark theme
  replay without losing direction, and exact EN geometry restore.
  Standalone settlement and district policy editor mirroring is covered by
  `RTL_EDITORS status=ok checks=513 policy=1
  settlement=1 rtl=1 en=1 pad=1 i18n=1` + `RTL_EDITORS_SMOKE OK`
  (`scripts/smoke_rtl_editors.sh`): both full-rect roots, columns, rows,
  grids, list/toolbar/action controls, the settlement release dialog, and the
  policy saved-preset delete confirmation inherit RTL on startup/locale change,
  numeric/coordinate inputs and bridge data fields stay LTR-readable, EN/DE
  stay LTR and restore exact EN geometry, and keyboard/pad modal paths leave
  bridge checksums unchanged. The blueprint editor, connected settlement screen (`settlement_screen.gd`),
  chat panel, benchmark/report screens and mod manager (including its live-pack rows/actions/preview) mirror as RTL proxies;
  in-game chat wiring and 3D labels still stay LTR, and reviewed RTL
  translations/glyphs/visual pass remain open (docs/16 §11c).
- Pack fonts are optional and accessibility-relevant: a pack may declare
  `font` or `fonts.body` / `fonts.display` plus up to four `fallbacks`
  (docs/16 §11d). The body font reaches the menu, world HUD, and editor through
  the shared root theme, and the menu title uses the display role. Missing
  glyphs fall through to the captured default font, so a partial or symbol-only
  pack never renders blank text. An invalid or missing `res://` path warns,
  sets `font_valid: false` on the pack, and keeps the default; a no-font pack
  leaves the default theme, default-theme font, and fallback font untouched.
  `PACK_FONTS status=ok checks=60 apply=1 fallback=1 invalid=1 rtl=1 default=1`
  (`scripts/smoke_pack_fonts.sh`) covers this, including an RTL pack whose
  numeric runs stay LTR and whose Latin glyphs use the fallback chain.
- Pack number formats are optional and locale-relevant: a pack may declare
  `number_format` with `group`, `decimal`, and `group_size` (1–4; docs/16
  §11f) so HUD/dashboard amounts, percentages, and coordinates use the
  locale's separators without a code change. A malformed declaration warns,
  reports `number_format_valid: false` with a reason, ignores the whole object
  (no partial apply), and falls back to the existing EN/DE formatting while
  the pack's strings still load; removal or change updates formatting on the
  next refresh/relaunch. Built-in EN/DE output is unchanged.
  `PACK_NUMBERS status=ok checks=116 default=1 custom=1 negative=1 invalid=1
  fallback=1 remove=1 i18n=1 readonly=1` plus `PACK_NUMBERS_SMOKE OK`
  (`scripts/smoke_pack_numbers.sh`) covers defaults, custom formats,
  negative/zero/large/rounding, invalid fallback, removal, localized
  templates, RTL/pseudo compatibility, and no pack/save/settings writes.
- Pack date/clock formats are optional and locale-relevant: a pack may declare
  `formats` with validated `date`, `time`, and `datetime` token patterns
  (`{year}`, `{month}`, `{day}`, `{hour}`, `{minute}`, `{second}`; docs/16
  §11g) for the simulated HUD day/clock cluster. EN/DE defaults keep the
  existing ISO date and 24-hour clock output. Save-slot dates and save-status
  times are left on their existing wall-clock/local-timezone display because
  they are not deterministic save metadata. A malformed, wrong-type,
  unknown-token, unclosed-token, or unknown-field declaration warns, reports
  `formats_valid: false` with a reason, ignores the whole object (no partial
  apply), and falls back to the locale defaults while the pack's strings still
  load; discovery, reload, and removal apply/restore formatting. RTL numeric
  runs and Wave 88 number formatting are unchanged.
  `PACK_DATES status=ok checks=163 default=1 override=1 reject=1 hud=1 rtl=1 i18n=1`
  plus `PACK_DATES_SMOKE OK` (`scripts/smoke_pack_dates.sh`) covers defaults,
  full/partial overrides, invalid warning/fallback, HUD integration, RTL/
  pseudo numeric runs, startup discovery, reload/removal, and no pack/save/
  settings writes.

### Wave 91 settings, overlay, and filter contracts (2026-12-31)

- **Overlay color modes:** `overlay_palette.gd` provides Off/High contrast/Protanopia/Deuteranopia/Tritanopia tables for service/utility coverage, served markers, tourism, zone fills/heat/previews/lots, demand/heatmap/land-value/road-access/road-tier ramps, utility lines, transit/bus markers/ribbons, pedestrian ribbons and traffic materials. `world_placement.gd` recolors live on color-mode changes and keeps HUD legends mode-coherent; wet road materials rebase without losing wet shading. Off matches every prior color/alpha exactly and restores the baseline signature; `OVERLAY_PALETTE status=ok checks=497 modes=5 off=1 live=1 invariants=1 photo=1 readonly=1 i18n=1` (`scripts/smoke_overlay_palette.sh`).
- **Overlay palette Copy / Export TSV:** `overlay_palette.gd` adds a static read-only export over the full palette model: all five color modes, the fixed category order, sorted entry keys and ramp indexes, localized EN/DE header/category/entry/status text, `#RRGGBBAA` values with three-decimal alpha, an Active column for the applied mode (never a filter), and `—` plus a localized Missing reason for non-color or invalid values. Copy records the exact TSV through the injectable clipboard seam and reports an unavailable clipboard honestly when headless; Export writes atomically (`.tmp` + rename) to `user://exports/overlay_palette.tsv` with 1,024-row / 1 MiB caps and a refusal path that preserves the final file. Changing the active mode or the locale never reorders rows, and the export mutates no palette, setting, store, or save. Headless contract: `OVERLAY_PALETTE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 missing=1 bounds=1 i18n=1 readonly=1` + `OVERLAY_PALETTE_EXPORT_SMOKE OK` (`scripts/smoke_overlay_palette_export.sh`); existing `OVERLAY_PALETTE` stays green.
- **Main-menu settings search:** focusable `SettingsSearch` + Clear filters settings rows/groups/action panels case-insensitively over localized labels/descriptions, option names and rebind actions. Hidden rows collapse without changing staged values, defaults/Reset/Save/Cancel stay intact, query resets on open/close, focus neighbors restore on clear/close, and EN/DE/pseudo/150% bounds hold: `SETTINGS_SEARCH status=ok checks=50 label=1 desc=1 option=1 action=1 pending=1 nomatch=1 reopen=1 reset=1 clear=1 keys=1 focus=1 pad=1 save=1 cancel=1 i18n=1 layout=1 nowrite=1` (`scripts/smoke_settings_search.sh`). The same run adds a generic coverage pass: every one of the 30 modeled `MenuSettings` rows is searched by its own EN and DE label and must be owned by a matched entry (28 rows live in this overlay; `slot_sort` and `zone_auto_grow` are panel-owned and must carry their export reason), every registered row must find itself through its own row text, every row container in the Settings column must be indexed (an unindexed row fails), a no-match query must hide every modeled row, and Clear must restore them: `SETTINGS_SEARCH_COVERAGE status=ok modeled=30 findable=28 panel=2 entries=40 en=1 de=1 nomatch=1 clear=1`.
- **Overlay data table filter:** `Ctrl+T` gains a 64-char filter + Clear matching displayed cell/header text; Copy/Export TSV use the visible filtered rows/headers, empty query preserves prior behavior, and grid/a11y/focus stay bounded (`DATA_TABLE_FILTER status=ok checks=205 match=1 nav=1 nomatch=1 empty=1 clear=1 copy=1 export=1 typed=1 pad=1 focus=1 i18n=1 bounds=1 readonly=1`; `scripts/smoke_data_table_filter.sh`).
- **Additional read-only controls:** achievements All/Earned/Claimed/Locked filter (`ACHIEVEMENTS_FILTER checks=235`) and Default/Name/Progress/Status sort (`ACHIEVEMENTS_SORT checks=303`), locate ID/Name/Age/Distance sort (`LOCATE_SORT checks=188`), notification text search (`NOTIFICATION_SEARCH checks=183`) and deterministic history sort (`NOTIFICATION_SORT`), research tree search (`RESEARCH_SEARCH checks=266`) and Default/Name/Status/Cost/Age sort (`RESEARCH_SORT checks=238`; filters first, deterministic id tie-breakers, sorted full-tree Copy/Export order, session reset on open/refresh persistence, bounded EN/DE/pseudo a11y and readonly), events kind filter (`EVENTS_KIND_FILTER checks=282`) and Default/Time/Kind/Status/Name sort (`EVENTS_SORT checks=90`; presentation-only, session reset on reopen, Left/Right/RTL cycling with polite live region, full-set Copy/Export in active sort order), photo gallery Newest/Oldest/Name sort (`PHOTO_GALLERY_SORT checks=94`), confirmed Delete all (`PHOTO_GALLERY_DELETE_ALL checks=55`), Copy path (`PHOTO_COPY_PATH checks=55`), and gallery metadata Copy/TSV export (`PHOTO_METADATA_EXPORT checks=70`), build catalog Default/Name/Cost/Age sort (`CATALOG_SORT checks=237`), land value Default/Value/Rent/Name sort (`LAND_VALUE_SORT checks=211`), F1 Budget breakdown Default/Name/Amount sort (`BUDGET_SORT checks=138`; presentation-only, session mode reset on dashboard open/close, Left/Right cycle with polite live region, canonical Copy/Export TSV unchanged), and bus line editor Delete with Cancel-first confirmation (`BUS_LINE_DELETE checks=45`). All are presentation/session filters or host-wired authoritative actions with bounded a11y and no new save fields.
- **Land value Copy / Export TSV:** the `Ctrl+V` land value panel adds focusable **Copy** and **Export TSV** actions after its rows (before **Close**), with `Ctrl+C` from any focus and pad `ui_accept`/A; headless copy reports the unavailable clipboard while recording the exact text. Export writes deterministic full-model Default-order rows (independent of presentation sort and the on-screen cap) to `user://exports/land_value.tsv` through an atomic `.tmp` + rename with injectable directory/bounds, 1,024-row / 1 MiB caps, TSV escaping, and `—` plus localized reasons for missing/non-finite values, rent, area, band, contributions, and signals. Closed/empty/unavailable/failed calls refuse without writing; status, announcements, a11y snapshot names/descriptions, EN/DE and pseudo-expanded bounds are localized. Headless contract: `LAND_VALUE_EXPORT status=ok checks=220 copy=1 export=1 deterministic=1 escape=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` + `LAND_VALUE_EXPORT_SMOKE OK` (`scripts/smoke_land_value_export.sh`); existing `LAND_VALUE_UI checks=306` (including tracked crime safety + land-value penalty coverage) and `LAND_VALUE_SORT checks=211` stay green, and the panel/model checksums and save bytes are unchanged.
- **Local content-mismatch screen:** missing/mismatched content save loads show a read-only Try again/Back overlay with EN/DE and a11y metadata; no substitution, remap, download, or save writes (`LOCAL_CONTENT_MISMATCH status=ok checks=104`).

### Wave 92 settings, overlay, and interaction contracts (2026-12-31)

- **Minimap:** color-mode palette for all seven layers plus per-layer legend row, deterministic one-way arrows on Base/Traffic/Zones, Base active construction-site markers joined to placement footprints with cap/skip/empty-state/hit-test coverage, Events active/upcoming markers from cached `events_state()` with ordering/skip/cap/legend/empty/photo/Reduced-motion/readonly coverage, and focusable Zoom +/Zoom −/Reset controls with keyboard `+`/`=`/`-`/`0`/`Home`, ring/wrap navigation, clamp/default refusals, RTL/150% layout and world key-routing preservation (`MINIMAP_ZOOM`, `MINIMAP_COLOR_MODE`, `MINIMAP_LEGEND`, `MINIMAP_ONEWAY`, `MINIMAP_CONSTRUCTION`, `MINIMAP_EVENTS`), and a second focusable Copy/Export pair exporting every modeled legend symbol as deterministic localized TSV with visibility/enabled state, exact colors, `—`/Missing reasons, atomic capped `minimap_legend.tsv` writes, and unchanged entries/view/source reads (`MINIMAP_LEGEND_EXPORT`).
- **Copy/export:** Controls reference and Notification history Copy/Export TSV under bounded atomic `user://exports/` files, plus F1 Budget breakdown TSV export; filtered views export visible rows only with explicit empty/no-match/oversize/IO refusals (`CONTROLS_COPY_EXPORT`, `NOTIFICATIONS_EXPORT`, `BUDGET_EXPORT`). The `Ctrl+A` achievements modal adds focusable **Copy** and **Export TSV** actions visible/enabled only while open with modeled data (Ctrl+C while focused, Left/Right switch, Enter/Space/A/click, pad, photo hide/refusal, no Tweens); both export the full deterministic model order independent of filter/sort/focus/payload order as localized 12-column TSV (`ID`, `Name`, `Description`, `Category`, `Status`, `Earned`, `Claimed`, `Progress`, `Target`, `Progress %`, `Reward`, `Missing`) with doubled-quote escaping, LF/trailing newline, `—` + explicit Missing reasons for absent/invalid/non-finite/negative fields, headless clipboard recording/unavailable status, and atomic `.tmp` + rename `user://exports/achievements.tsv` with injectable dir, 1,024-row/1 MiB caps, overwrite/dir-target/IO-failure refusals; status ≤160, live ≤120, action a11y names/descriptions ≤120/240 after pseudo expansion, unchanged store/save/checksums, EN/DE keys under `base.ui.achievements.*` (world table 5337). Contract: `ACHIEVEMENTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 filter=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` + `ACHIEVEMENTS_EXPORT_SMOKE OK ...` (`scripts/smoke_achievements_export.sh`).
- **Filters/sorts:** Construction queue sort after status filter, Service staffing status filter, Research status filter combined with search and Default/Name/Status/Cost/Age sort, Production site filter, Locate district/settlement facets, and F1 weather wind row; all session-state/read-only with bounded a11y and keyboard/pad paths (`CONSTRUCTION_SORT`, `SERVICE_STAFFING_FILTER`, `RESEARCH_STATUS_FILTER`, `RESEARCH_SORT`, `PRODUCTION_FILTER`, `LOCATE_DISTRICT_FILTER`, `WEATHER_WIND_ROW`).
- **Workshop recipe action:** the F1 **Resources & production** panel adds a focusable **Recipe** action with a gold focus ring, 120/240-clipped localized a11y name/description, keyboard Enter/Space/A, pad A, Left/Right action switching, and click activation; accepted and refused switches use a ≤160-character status and polite ≤120-character live announcement with localized EN/DE reasons, while photo mode hides/refuses the panel and read-only content surfaces `content_read_only` (`PRODUCTION_RECIPE status=ok checks=<n> bridge=1 switch=1 persist=1 refusal=1 readonly=1 focus=1 pad=1 copy=1 export=1 i18n=1 checksum=<16 hex>`; `scripts/smoke_production_recipe.sh`).
- **Profiles/settings:** safe local profile rename with symlink/path validation (`PROFILE_RENAME`), versioned SHA-256 Settings Export/Import all-or-nothing apply/rollback (`SETTINGS_EXPORT_IMPORT`), and RTL multiplayer time-vote/placement panels (`RTL_MP_PANELS`).
- **Loan/bus tools:** custom loan Borrow form with authoritative quote/limits/refusal codes (`LOAN_BORROW`) and bus line Duplicate with deterministic unique naming/one authoritative charge (`BUS_LINE_DUPLICATE`).

### Wave 96 overlay data table sort (2026-12-21)

- **Overlay data table sort:** `Ctrl+T` adds a focusable Sort button cycling Default → each visible column ascending/descending with numeric-aware comparison (plain signed decimals and trailing `%`, numeric before text in ascending order), case-insensitive lexicographic fallback, and original model row index ascending tie-breaks in both directions; sort applies after the 64-char filter and before grid rows, a11y labels, focus/navigation indices, Copy TSV, and Export TSV bounds, disables cleanly on empty/unavailable tables, resets on Open, preserves filter-field typed/caret keys, grid navigation, RTL/focus styles, Copy/Export/Close, and bounded polite status/live announcements; EN/DE keys under `base.ui.data_table.sort.*` (world table 5,732 keys); read-only with no store/save/render checksum changes (`DATA_TABLE_SORT status=ok checks=155 column=1 asc=1 desc=1 filter=1 export=1 tie=1 focus=1 pad=1 i18n=1 readonly=1`; `scripts/smoke_data_table_sort.sh`).

### Wave 97 loans sort (2026-12-21)

- **F1 Loans & debt sort:** one focusable Sort control cycles Default (exact persisted row order and legacy Copy/Export bytes), Remaining principal, Interest/day, Payoff day, and Original amount with numeric-aware ascending comparison, missing/non-positive values last, and loan-index then payload-position tie-breakers; sorting applies after filtering and before the eight-row display cap, a11y text, and Copy/Export, resets to Default on reveal/open and closed payloads, survives refreshes while open, and is session-only with no store or save writes; Left/Right cycle with RTL mirroring, Enter/Space/A/click cycle forward, Up/Down move to Export/Copy, polite live announcements are bounded, photo mode hides and refuses, and EN/DE keys live under `base.ui.debt.sort.*` (`LOANS_SORT status=ok checks=<n> principal=1 interest=1 payoff=1 amount=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1`; `scripts/smoke_loans_sort.sh`, two identical isolated runs).

### Wave 97 season panel sort (2026-12-21)

- **Season & weather sort:** the F1 **Season & weather** section adds one focusable **Sort** control after the Wind row and before **Copy** / **Export TSV**. It cycles Default → Day → Weather type → Intensity → Construction effect → Heating demand (Left steps back; Right/Enter/Space/A, pad A, or click steps forward) with a localized `Sort: {mode}` label and bounded a11y name/description. Only the three forecast rows reorder; the current-conditions rows and Wind stay pinned. Comparisons are numeric-aware and locale-independent: Day ascending, Weather type canonical clear → rain → snow (unknown after), Intensity strongest first, Construction effect slowest speed first, Heating demand highest first; ties compare forecast day ascending (unknown last), then row kind (modeled before missing), then original offset. Display, a11y labels, forecast expansion identity, and Copy/Export TSV share one order; Default is the exact legacy order and byte-identical Copy/Export output. Session-only: resets to Default on dashboard open (reveal) or when the section loses its model, survives refreshes, and never writes a store, checksum, or save. Empty/unavailable/closed states refuse selection, announcements are polite and bounded, Reduced motion is instant, and photo mode hides/refuses the control. EN/DE adds 11 `base.ui.season.sort.*` keys. Headless contract: `SEASON_SORT status=ok checks=<n> day=1 weather=1 intensity=1 effect=1 heat=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1` + `SEASON_SORT_SMOKE OK ...` (`scripts/smoke_season_sort.sh`, two identical isolated runs).

### Wave 100 color mode Copy / Export TSV (2026-12-22)

- **Color mode Copy / Export TSV:** `color_mode.gd` adds a static read-only export over the full color-mode model: every mode in display order, a fixed section order (mode summary, semantic roles, editor materials, readability metrics), localized EN/DE header/section/role/material/status text, `#RRGGBBAA` values with three-decimal alpha, Enabled and Active columns (the active mode is marked, never filtered), and `—` plus a localized Missing reason for absent or invalid values. Copy records the exact TSV through the injectable clipboard seam and reports an unavailable clipboard honestly when headless; Export writes atomically (`.tmp` + rename) to `user://exports/color_mode.tsv` with 1,024-row / 1 MiB caps and a refusal path that preserves the final file. Changing the active mode or the locale never reorders rows, and the export mutates no palette table, setting, store, or save. Headless contract: `COLOR_MODE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 missing=1 bounds=1 i18n=1 readonly=1` + `COLOR_MODE_EXPORT_SMOKE OK` (`scripts/smoke_color_mode_export.sh`); existing `MENU_COLOR_MODE`, `MINIMAP_COLOR_MODE`, and `OVERLAY_PALETTE` stay green.

### Wave 103 main menu 200% scroll (2026-12-23)

- **Main menu reachability at 200%:** the compact three-column icon grid keeps **Continue** as a labelled primary action and fits all remaining tiles without scrolling at 100/150/200%; `MenuScroll` stays as a focus-following fallback (`follow_focus`) for short windows, with the scrollbar width reserved only while scrolling. Every tile carries a localized tooltip and accessibility name/description, and `UiTheme.button_label()` preserves the legacy label for tests/payloads. The shared layout smoke asserts every menu button stays inside the scroll viewport and the focus chain reaches Quit: `LAYOUT_200 status=ok checks=15 en=ok de=ok pseudo=ok scale=2.0`; the world 200% smoke pins `LAYOUT_200_MENU status=ok buttons=8 focus=quit scroll=1` (`godot/layout_200_smoke.gd`).

### Wave 104 text-input/hotkey isolation (2026-12-25)

- **Text-input/hotkey isolation audit:** `ui_focus.gd` (`has_text_input_focus()`) now gates world/dashboard shortcuts, modal toggle chords, the pause menu's text-edit bypass, blueprint-browser and editor hotkeys, and polled Mayor/editor camera movement while any visible `LineEdit`/`TextEdit` owns focus. Typing/IME/Shift text and caret/editing shortcuts stay in the focused field; Enter follows the panel search/confirm convention; Escape closes/clears per panel convention (production search closes the dashboard via a signal, data-table filter is modal; locate/build catalog/research/controls/notifications/save-as keep their existing rules); Tab traversal/focus ring works; Ctrl+A/C/X/V/Z are not stolen by world chords (headless has no clipboard; Ctrl+V is exercised only where clipboard support exists and a unicode paste-shaped event covers headless); polled WASD/QE camera movement stops while text is focused and resumes when it is not; unfocused F1/Ctrl+F/Ctrl+B/Escape still work. Contract: `INPUT_ISOLATION status=ok checks=<n> fields=9 letters=1 chords=1 caret=1 enter=1 escape=1 tab=1 camera=1 unfocused=1 readonly=1 checksum=<8 hex>` + `INPUT_ISOLATION_SMOKE status=ok`, two identical isolated runs (`scripts/smoke_input_isolation.sh`; docs/100 B-326).

### Wave 105 text-input/hotkey isolation extension (2026-12-25, #1357)

- **Remaining player text inputs audited:** the same real-`InputEventKey` smoke now also covers loans repay amount, world settlement rename, the six bus-line editor fields, chat draft, main-menu Settings search, save-slot search, inline slot rename, profile name/rename, mod-manager search, policy-editor seed/name/allowlist/saved preset, district-panel seed, settlement-editor name, settlement-screen rename, blueprint-browser root/filter, playtest-capture tester/build/seed/hardware/display/fps-notes, issue descriptions and stage notes plus its notes `TextEdit`, voxel-editor placement id, editor blueprint name/author/tags, and the editor-help filter (`56` fields total). Standalone panel surfaces are audited in isolation from the world scene's input handlers, and the final digest includes deterministic per-surface snapshots. Leaks fixed: playtest-capture F5/F6/F7/F8/F11 shortcuts ignore text focus; settlement-editor key shortcuts ignore LineEdit focus; the bus-line editor modal no longer receives unhandled keys such as Ctrl+B while a field owns focus; and editor-help F12 no longer closes the overlay while its filter field owns focus (Escape/modal close conventions and unfocused F12 still work). Main-menu save-slot Ctrl+C remains the intentional documented panel shortcut. Contract: `INPUT_ISOLATION status=ok checks=2547 fields=56 letters=1 chords=1 caret=1 enter=1 escape=1 tab=1 camera=1 unfocused=1 readonly=1 checksum=5f6cdcbf` + `INPUT_ISOLATION_SMOKE status=ok`, two identical isolated runs (`scripts/smoke_input_isolation.sh`; docs/100 B-326); no new locale keys at that step (the later Wave 105 live-pack section adds 52 keys and raises the floor at that step to `editor=399 world=7638 content=34`; compact HUD keys later raise it to 7643 and the remaining Wave 106 additions bring the current floor to `editor=399 world=7982 content=34`; see [[16 - Localization]]).

### Compact icon-first HUD accessibility (2026-12-25)

- **Icon-only actions:** every HUD action button, time control and details toggle uses `UiTheme.set_icon_button()` with a runtime-rasterized SVG icon (autoload-owned cache cleared on tree exit; no stale import-cache dependency or static Resource lifetime), localized hover tooltip, accessibility name and bounded description; `Design.button_label()` preserves the legacy text label for tests and payloads. The top-left summary card exposes an icon-only **Show/Hide HUD details** focusable toggle (focus ring from the shared button preset) that reveals the full legacy stats/instructions scroll; alerts, road-width readout and bulldoze readout remain visible outside the collapsible block. All icon controls follow Dark/Light/High-contrast semantic colours and remain in the focus audit (`48` scenes, `673` controls, 0 orphans). Contract: `HUD_LIGHT status=ok checks=362 ...` (`scripts/smoke_hud_light.sh`); `RTL_WORLD_HUD_SMOKE OK` validates mirroring and details accessibility at 100/150/200%; the 5 new `base.ui.hud.compact.*`/`details.*` keys raised the floor at that step to `editor=399 world=7643 content=34`; the current floor is `editor=399 world=7982 content=34` after the remaining Wave 106 additions (see [[16 - Localization]]).

### Wave 104 F1 dashboard 200% panel audit (2026-12-25)

- **F1 dashboard panels at 200%:** the world 200% smoke audits all sixteen newer F1 dashboard panels (`dashboard_index`, demand, production, zone mix, district budgets, budget breakdown, happiness breakdown, zone growth, maintenance, advisor, loans, season & weather, service staffing, age roadmap, events summary, construction queue) in the real dashboard at the 960x540 logical viewport, in EN, DE, and pseudo-locale. It checks live state and deterministic populated fixtures, sort cycling, production search/filter, service-staffing and construction-queue filters, copy status states, and the zone-growth/maintenance/loans confirm and borrow footers: every panel stays horizontally inside the dashboard scroll column and viewport, text and minimum-size controls do not clip or overlap, wrapped labels stay readable, hit targets stay at least 18 px, horizontal text overflow is opted out with `clip_text`/ellipsis where intended, every visible focusable control is reachable by focus/`follow_focus` inside the scroll viewport, the last row and bottom hint are reachable, and restoring the opening scale restores the normal 1920x1080 layout. The audit found and fixed zero-alpha polite live labels whose long DE/pseudo announcements forced the whole dashboard column wider than the viewport, plus single-line row and filter labels in production, district budgets, service staffing, season, and other newer panel rows that expanded their panel minimum width under pseudo text; they now use the existing clip + ellipsis pattern and do not change 100%/150% layouts when text fits. Contract: `LAYOUT_200_PANELS status=ok panels=16 checks=<n> en=1 de=1 pseudo=1 scroll=1 focus=1 actions=1 footers=1 restore=1 overflow=0` alongside the existing `LAYOUT_200_WORLD`, `LAYOUT_200_DISTRICT`, and `LAYOUT_200_MENU` markers (`scripts/smoke_layout_200.sh`, `godot/layout_200_smoke.gd`).

### Wave 106 read-only content browser coverage (2026-12-26)

- **Content browser search/export + mod-manager entry:** `godot/content_browser.tscn` + `godot/content_browser.gd` add a focusable localized search/filter field and focusable Copy / Export TSV buttons on top of the read-only browser, plus `godot/mod_manager.gd` adds a focusable localized **Content browser** launch entry in its live-pack section. Search covers the whole selected kind (`All` + six) with deterministic bridge cursor paging (200-entry pages) capped at 1,024 scanned entries, trim/case-insensitive matching over id, kind, name key, pack/version, source, and definition JSON value, canonical order, cap-truncation status, kind relink/reset, clear/reset, and `ui_focus.gd` typed-key isolation; snapshot and a11y live status reflect search state. Copy and Export TSV serialize the current deterministic filtered result set (kind + namespace + search, canonical `(kind, id)` order) with fixed columns `kind,id,name,source,pack_id,pack_version,definition`, `—` missing markers, backslash/tab/CR/LF escaping, honest clipboard seam/headless refusal, and atomic `user://exports/content_browser.tsv` writing (injectable temp dir, `.tmp` + rename, 1,024-row/1 MiB caps, explicit localized `no_rows`/`rows_cap`/`bytes_cap`/`mkdir_failed`/`open_failed`/`write_failed`/`rename_failed` failures); export is the only write and status/live text stays <=120 chars without temp-path leakage. The mod-manager launch button is focusable/reachable (`open_browser` after `live_cancel`), opens `res://content_browser.tscn` via a safe helper seam over the held bridge live pack, stays read-only, mirrors under RTL/LTR text, and fits the 200% 960x540 layout. Every player-facing label, status, tooltip, and accessibility name/description resolves through EN/DE `base.ui.content_browser.*` (132 keys) and `base.ui.mod_live_pack.*` (57 keys; current world floor 7982); dynamic a11y clips to 120 chars; the root mirrors through `UiDirection.apply_root()` with LTR ids/keys/checksums/search/details/status and restores exact LTR geometry; theme-token roles replay on Dark/Light/High contrast; no animations/timers run; and the compact layout fits the 960x540 logical 200% viewport in EN/DE/pseudo. Contract: `CONTENT_BROWSER status=ok checks=839 pack=copper:age version=0.1.0 kinds=6 all=11 parity=1 paging=1 search=1 copy=1 export=1 missing=1 empty=1 error=1 readonly=1 a11y=1 rtl=1 layout=1 locale=1` + `CONTENT_BROWSER_SMOKE OK`, two identical isolated runs with only the allowed export TSV in the injected temp export dir (`scripts/smoke_content_browser.sh`, docs/100 B-343); `LIVE_PACK_SELECTION status=ok checks=135 catalog=1 invalid=1 persist=1 cancel=1 clear=1 reload=1 refuse=1 profile=1 theme=1 rtl=1 focus=1 i18n=1 browser=1 readonly=1` (`scripts/smoke_live_pack_selection.sh`, docs/100 B-332). Focus/theme/layout/RTL audits now include this scene (see the Wave 106 UI audit coverage section below).
### Wave 106 UI audit coverage (2026-12-26)

- **Focus audit:** `godot/focus_audit.gd` now mounts the real read-only content browser scene and the three real multiplayer debug panel scripts (`recipe_ui_panel.gd`, `road_width_ui_panel.gd`, `mp_move_ui_panel.gd`) with deterministic fixtures, in addition to the existing 44 scenes. The content browser is audited in its base/no-live-pack state (disabled Prev/Next are excluded, kind buttons/search/clear/copy/export/reload remain a closed ring); all three debug panels are visible with populated state and status text. Every focusable control must still resolve its explicit neighbours, form closed next/previous rings with zero orphans, draw a visible non-zero focus style clearing 3:1 in Dark/Light/High contrast, and sit outside invisible/disabled containers; standalone fixtures leak no nodes. Contract: `FOCUS_AUDIT status=ok scenes=48 controls=673 rings=1 orphans=0` (`scripts/smoke_focus_audit.sh`).
- **Theme matrix:** the three-mode matrix now covers 30 surfaces (`THEME_MATRIX status=ok modes=3 surfaces=30 checks=212 contrast=1`), adding `content_browser` (background + primary title tokens), `mp_recipe_panel`, `mp_road_width_panel`, and `mp_move_panel`. The recipe panel's previously hard-coded dark palette was migrated to the shared `UiTheme` token roles (surface/border/text/muted/accent/danger and secondary button styles) and the three debug panels use an opaque `surface` panel fill, replay on live root theme changes, and were explicitly refreshed on each Settings Theme switch in the matrix. Every added surface resolves to the active palette, differs across Dark/Light/High contrast, and clears WCAG AA. Existing markers, MP client checksums, and layout dimensions are preserved (`scripts/smoke_theme_matrix.sh`, two identical isolated runs).
- **200% layout:** `godot/layout_200_smoke.gd` adds `LAYOUT_200_WAVE106 status=ok panels=4 checks=170 en=1 de=1 pseudo=1 focus=1 actions=1 overflow=0` alongside the existing `LAYOUT_200_WORLD`, `LAYOUT_200_PANELS`, `LAYOUT_200_DISTRICT`, and `LAYOUT_200_MENU` markers (`scripts/smoke_layout_200.sh`). It audits the real content browser at the 960x540 logical viewport with the committed `copper:age` live pack seeded in-process and cleared afterwards, and the recipe / road-width / building-move panels at the client's top-right anchor. In EN/DE/pseudo it checks viewport/container fit, wrapped-label clipping, 18 px minimum hit targets, scroll-container horizontal modes, content presence, every visible focusable action reachable inside the viewport (scrolling the browser list/detail when needed), action button counts/labels/tooltips, and zero horizontal/vertical overflow; restoring the opening scale remains unchanged.
- **RTL panel coverage:** `RTL_MP_PANELS status=ok checks=4987 rtl=1 en=1 pad=1 layout=1 data=1 i18n=1` now also mounts the real recipe, road-width, and building-move panels. It verifies LTR/DE baselines; explicit RTL pack (`xx`) and explicit LTR override (`he`) directions; pseudo-RTL with an LTR-pseudo baseline so mirrored panel roots/rows/labels/buttons match heights and widths exactly; explicit LTR data labels/layout while localized labels and buttons remain bidi-isolated pseudo-RTL; raw recipe/road/move fixtures unchanged; bounded a11y roles/live regions/labels and identical restore structure; focus ownership and physical key actions (`D` recipe cycle, `=`/`-` width, `R` rotate) under RTL; and exact EN geometry/text/a11y restore. The content browser's own RTL mirror/restore, LTR data, and geometry restore remain covered by `CONTENT_BROWSER ... rtl=1` in `scripts/smoke_content_browser.sh` (not duplicated in the MP smoke). No shared locale keys were added.

## 7. Testing

```bash
GODOT=/path/to/godot ./scripts/smoke_display_settings.sh
GODOT=/path/to/godot ./scripts/smoke_advisor_actions.sh
GODOT=/path/to/godot ./scripts/smoke_vsync_settings.sh
GODOT=/path/to/godot ./scripts/smoke_ui_scale.sh
GODOT=/path/to/godot ./scripts/smoke_settings_reset.sh
GODOT=/path/to/godot ./scripts/smoke_keybinds.sh
GODOT=/path/to/godot ./scripts/smoke_menu_settings.sh
GODOT=/path/to/godot ./scripts/smoke_toast_prefs.sh
GODOT=/path/to/godot ./scripts/smoke_toast_center.sh
GODOT=/path/to/godot ./scripts/smoke_toast_focus.sh
GODOT=/path/to/godot ./scripts/smoke_notification_actions.sh
GODOT=/path/to/godot ./scripts/smoke_notification_filter.sh
GODOT=/path/to/godot ./scripts/smoke_notification_sort.sh
GODOT=/path/to/godot ./scripts/smoke_notification_unread.sh
GODOT=/path/to/godot ./scripts/smoke_toast_a11y.sh
GODOT=/path/to/godot ./scripts/smoke_action_rebind.sh
GODOT=/path/to/godot ./scripts/smoke_keybind_import_picker.sh
GODOT=/path/to/godot ./scripts/smoke_gamepad_rebind.sh
GODOT=/path/to/godot ./scripts/smoke_keybind_conflicts.sh
GODOT=/path/to/godot ./scripts/smoke_keybind_conflicts_export.sh
GODOT=/path/to/godot ./scripts/smoke_keybind_conflicts_sort.sh
GODOT=/path/to/godot ./scripts/smoke_color_mode.sh
GODOT=/path/to/godot ./scripts/smoke_contrast_audit.sh
GODOT=/path/to/godot ./scripts/smoke_layout_150.sh
GODOT=/path/to/godot ./scripts/smoke_layout_200.sh
GODOT=/path/to/godot ./scripts/smoke_rtl_layout.sh
GODOT=/path/to/godot ./scripts/smoke_rtl_world_hud.sh
GODOT=/path/to/godot ./scripts/smoke_rtl_panels.sh
GODOT=/path/to/godot ./scripts/smoke_rtl_editors.sh
GODOT=/path/to/godot ./scripts/smoke_pack_fonts.sh
GODOT=/path/to/godot ./scripts/smoke_pack_numbers.sh
GODOT=/path/to/godot ./scripts/smoke_pack_dates.sh
GODOT=/path/to/godot ./scripts/smoke_reduced_motion.sh
GODOT=/path/to/godot ./scripts/smoke_reduced_motion_ui.sh
GODOT=/path/to/godot ./scripts/smoke_reduced_motion_audit.sh
GODOT=/path/to/godot ./scripts/smoke_objective_card.sh
GODOT=/path/to/godot ./scripts/smoke_autosave.sh
GODOT=/path/to/godot ./scripts/smoke_autosave_hotswap.sh
GODOT=/path/to/godot ./scripts/smoke_camera_settings.sh
GODOT=/path/to/godot ./scripts/smoke_privacy_consent.sh
GODOT=/path/to/godot ./scripts/smoke_profile_settings.sh
GODOT=/path/to/godot ./scripts/smoke_profile_picker.sh
GODOT=/path/to/godot ./scripts/smoke_main_menu.sh
GODOT=/path/to/godot ./scripts/smoke_pause_menu.sh
GODOT=/path/to/godot ./scripts/smoke_controls_overlay.sh
GODOT=/path/to/godot ./scripts/smoke_controls_filter.sh
GODOT=/path/to/godot ./scripts/smoke_time_controls.sh
GODOT=/path/to/godot ./scripts/smoke_dashboard_index.sh
GODOT=/path/to/godot ./scripts/smoke_time_rebind.sh
GODOT=/path/to/godot ./scripts/smoke_toast_center.sh
GODOT=/path/to/godot ./scripts/smoke_toast_focus.sh
GODOT=/path/to/godot ./scripts/smoke_notification_actions.sh
GODOT=/path/to/godot ./scripts/smoke_notification_filter.sh
GODOT=/path/to/godot ./scripts/smoke_notification_sort.sh
GODOT=/path/to/godot ./scripts/smoke_notification_unread.sh
GODOT=/path/to/godot ./scripts/smoke_toast_a11y.sh
GODOT=/path/to/godot ./scripts/smoke_gamepad_playthrough.sh
GODOT=/path/to/godot ./scripts/smoke_ui_perf.sh
GODOT=/path/to/godot ./scripts/smoke_minimap.sh
GODOT=/path/to/godot ./scripts/smoke_minimap_zoom.sh
GODOT=/path/to/godot ./scripts/smoke_minimap_layers.sh
GODOT=/path/to/godot ./scripts/smoke_minimap_districts.sh
GODOT=/path/to/godot ./scripts/smoke_minimap_transit.sh
GODOT=/path/to/godot ./scripts/smoke_minimap_color_mode.sh
GODOT=/path/to/godot ./scripts/smoke_minimap_construction.sh
GODOT=/path/to/godot ./scripts/smoke_minimap_events.sh
GODOT=/path/to/godot ./scripts/smoke_minimap_legend_export.sh
GODOT=/path/to/godot ./scripts/smoke_locale.sh
GODOT=/path/to/godot ./scripts/smoke_layout.sh
```

The settings smokes use isolated `user://` paths, so they never touch the real `settings.cfg`. `smoke_profile_settings.sh` runs the resolver with no argument, `--profile`, a traversal id, the environment variable, and a two-process restart; every run prints `PROFILE_SETTINGS status=ok checks=<n> default=1 legacy=1 isolate=1 sanitize=1 persist=1`. `smoke_profile_picker.sh` runs under an isolated `XDG_DATA_HOME` and proves the menu picker end to end (cycle, create/sanitize, persistence across restart, CLI/env override lock, no cross-profile writes, pad/Reduced-motion, EN/DE/pseudo), printing `PROFILE_PICKER status=ok checks=22 show=1 cycle=1 create=1 sanitize=1 persist=1 override=1 isolated=1 pad=1 i18n=1` and `PROFILE_DELETE status=ok checks=39 confirm=1 refuse=1 remove=1 refresh=1 pad=1 i18n=1` plus `PROFILE_PICKER_SMOKE OK`. A manual pass should still change each value, cancel once, save once, restart the game, and confirm the value stuck.

## 8. Related

- [[86 - Front End Shell]] — menus, scene map, slot picker.
- [[100 - Manual Test Checklist]] — Route F covers UI and accessibility.
- [[101 - Phase 8 Release Readiness]] — release-level gaps.
- [[107 - Privacy and Crash Consent]] — crash-report consent, local evidence, deletion.
- [[16 - Localization]] — EN/DE strings and number formatting.
- [[30 - Editor Shell]] — editor focus and a11y model.
