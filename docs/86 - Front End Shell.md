---
title: Front End Shell
project: Townsmith
status: active
updated: 2026-12-26
tags:
  - townsmith
  - ui
  - shell
  - gamepad
---

# 86 — Front End Shell

> [!abstract] What this is
> The first player-facing entry scene. It replaces the old “boot straight into the Phase 0 terrain demo” behavior with a small keyboard/gamepad navigable launcher over the existing previews. It is not an account menu: saves are three local slots (see §4.1), and there are no accounts. Settings persist master volume, mute, and window mode in `user://settings.cfg`.

Related: [[00 - Start Here]], [[02 - Game Design]], [[30 - Editor Shell]], [[44 - Mayor Mode]], [[57 - Dashboard and Advisor]], [[85 - Connected Settlement Surface]].

## 1. Scene map

`godot/project.godot` now starts at `main_menu.tscn`.

| Menu item | Target | Notes |
|---|---|---|
| New City | `world_placement.tscn` | Existing Mayor dashboard / placement preview |
| Blueprint Editor | `editor.tscn` | Existing voxel authoring space |
| Terrain Preview | `main.tscn` | Phase 0 terrain and city benchmark scene |
| Multiplayer | `mp_world_client.tscn` | Needs `townsmith-server --listen PORT` |
| Profile | In-menu overlay | Active profile id; cycles `default` + `user://profiles/<id>`, creates sanitized names, deletes an inactive named profile after Cancel-default confirmation; persists only `user://profile.cfg` |
| Settings | In-menu overlay | Master volume, mute, and window mode (windowed/fullscreen/borderless), persisted locally |
| Quit | — | Exits the process |

The menu forwards `--smoke`, `--volume-smoke`, and `--world-placement-smoke` to `main.tscn`, so `scripts/smoke_godot.sh` and the existing headless gates keep working unchanged.

## 2. Controls

- Up/Down or D-pad: move focus with a visible ring (the **Profile** row sits before **Settings**).
- Enter / south face: activate.
- Esc / east face: close the Settings or Profile overlay, or return focus to New City.
- The Settings overlay edits master volume (0–100), mute, and window mode (windowed/fullscreen/borderless), previews live, saves to `user://settings.cfg`, and restores the snapshot on Cancel. Window mode is a no-op under the headless driver. Missing/corrupt/future-version files fall back to 100/unmuted/windowed.

All strings are keyed through `world_i18n.gd` in English and German. The menu includes the Profile picker and delete keys; the current suite reports `LOCALE_CHECK editor=399 world=7982 content=34 missing_de=0 status=ok`.

## 3. Smoke

```bash
GODOT=/path/to/godot ./scripts/smoke_main_menu.sh
```

The script builds the debug extension, imports with one retry, runs the menu twice, and requires identical markers:

```text
MAIN_MENU status=ok buttons=8 focus=new_city checks=N checksum=2cf1465e continue=1 disabled=1 newest=1 corrupt=1
MAIN_MENU_SETTINGS status=ok volume=37 muted=true checks=9
MENU_DISPLAY status=ok checks=13 fullscreen=1 cancel=1
### Accessibility

The menu and Settings overlay expose `accessibility_name`/bounded descriptions for the title, subtitle, every button, the hint/footer, and each settings control. Hint changes are a polite live region; settings save failures are assertive. `accessibility_snapshot()` mirrors the model, and the smoke prints `MAIN_MENU_A11Y status=ok checks=14` without changing `MAIN_MENU checksum=2cf1465e` or the settings marker. World locale keys are 7982.

MAIN_MENU_SMOKE runs=2 status=ok ...
MAIN_MENU_FORWARD --smoke chunks=9 status=ok
```

The forward probe runs the legacy `-- --smoke` path and asserts the terrain streaming marker, proving the menu does not hide the Phase 0 gate.

The profile picker has its own isolated contract:
`GODOT=/path/to/godot ./scripts/smoke_profile_picker.sh` runs the real main menu under a temporary `XDG_DATA_HOME` and prints `PROFILE_PICKER status=ok checks=22 show=1 cycle=1 create=1 sanitize=1 persist=1 override=1 isolated=1 pad=1 i18n=1`, `PROFILE_DELETE status=ok checks=39 confirm=1 refuse=1 remove=1 refresh=1 pad=1 i18n=1`, and `PROFILE_PICKER_SMOKE OK` (with restart, CLI-override, and env-override helper markers).

## 4. Save state and corrupt-save handling

The menu probes `user://world_placement/world.json` read-only before it builds the item list:

- `present` = the file exists with a non-zero size; `corrupt` = present but not a JSON object (parse failure, non-dictionary root, or unreadable non-empty file). Files above 4 MiB count as present without parsing.
- Continue is permanent and first. With no save at all it is disabled, focus-skipped, and its screen-reader description is `No saved city yet`.
- With a readable save it loads the newest readable slot by the picker's **Age** rule (simulated days descending, missing values last, slot number tie-break), skipping corrupt/unreadable slots. With more than one readable slot, a separate **Load Game** entry opens the picker.
- A corrupt-only menu keeps Continue activatable; pressing it changes nothing and puts `No saved city can be read…` inline. A menu-started deep load failure returns to the menu with the error in the footer.
- The world scene maps `corrupt_save` / `invalid_json` load failures to `This save is corrupt and cannot be loaded.` instead of the generic load-failure modal.

The menu smoke prints `MAIN_MENU_SAVE status=ok present=true corrupt=false resume=true` and `... corrupt=true resume=false` for isolated fixtures; `MAIN_MENU` stays `buttons=8 checksum=2cf1465e continue=1 disabled=1 newest=1 corrupt=1` without a save.

## 4.1 Save slot picker (2026-12-06)

When more than one readable slot exists, **Load Game** opens a modal picker; Continue itself always takes the newest readable slot:

- Three rows (`Slot 1..3`) show `Empty`, `Corrupt save`, or `name · date · size`; corrupt and empty rows are disabled for Resume but corrupt rows can be deleted.
- Each present row has **Rename** and **Delete** actions. Rename uses an inline 24-character field and writes `slots/slot-N.meta.json` (`{name, updated_unix}`); the save JSON is never modified and unnamed slots get no sidecar. Delete asks `Delete slot N?` with Cancel focused, then removes only that slot's save and sidecar.
- **Duplicate** (or `C`) copies the focused readable slot into the first free slot: the save JSON is byte-identical, a named source gets a localized ` (copy)` suffix with a fresh `updated_unix`, and the source is never modified. With no free slot the action is disabled and reports `No free slot to duplicate into.`
- The newest readable slot is focused first; keyboard/gamepad/mouse select, Esc/B cancels.
- A focusable **Sort** row above the slots offers **Name** (slot order, default), **Population**, **Age** (simulated days), and **Saved** (most recently modified save file first). Population/Age/Saved sort descending, a slot with missing or invalid `info.json` values or a missing saved file sorts last, and ties fall back to slot number. The choice persists as `[gameplay] slot_sort`; a hand-edited unknown value falls back to Name. Sorting is display-only: row actions keep their slot numbers, so rename/delete/duplicate still target the same file. `SLOT_SORT status=ok name=1 population=1 age=1 saved=1 missing=1 persist=1` (`MAIN_MENU_SLOTS checks=68`).
- A slot with a preview image (`slots/slot-N.thumb.png`, written best-effort after each save) shows a 64×36 thumbnail at the start of its row; slots without one keep the text-only row. A `slots/slot-N.info.json` sidecar written on every slot save adds `Pop <n> · Day <n>` to the row; it is display-only, separate from the rename sidecar, and a malformed or missing file simply drops the numbers. Thumbnails are deleted with the slot and never block loading.
- The same info sidecar carries additive city metadata written on every slot save path (manual/quick save, pause Save to slot, async autosave finish, and Save As) from authoritative runtime values: `city_age` (`wood`/`masonry`/`industrial`/`modern`/`information`), `city_tier` (1-based age index), `completed_buildings`, and `placement_count`. Cards show the localized `Age <age> · Tier <tier> · Buildings <count>` segment and the screen-reader description appends the same details; legacy files missing fields and wrong-typed, malformed, out-of-range, or mismatched values render as `—`, never a fake zero. Writes stay atomic through `SaveSlots.merge_info`, preserving `thumbnail_pose` and unknown future keys; sort order still uses `population`/`age_days`. Contract: `SLOT_METADATA status=ok checks=27 age=1 tier=1 buildings=1 legacy=1 fallback=1 a11y=1 pad=1 i18n=1` and `SLOT_METADATA_WRITE status=ok checks=24 manual=1 pause=1 async=1 save_as=1 pose=1 atomic=1 fields=1` via `scripts/smoke_slot_cards.sh` (which also keeps `SLOT_CARDS checks=41` unchanged).
- The display-only info sidecar also records the live content-pack identity when one is present in the save header: `content_pack_id`, `content_pack_version` (when the header carries `pack_version`, as server v3 does; bridge D-034 v2 has no version member), and optional `content_pack_checksum` (`pack_checksum` from bridge v2, `documents_checksum` from server v3). Base-only saves (outer v1, no `content` object) omit all three keys so legacy sidecar shape and bytes stay unchanged; a clean sidecar refresh is a byte-preserving no-op. Reads parse only the bounded, read-only save header (4 MiB cap, malformed/missing/oversized ignored) and never load or rewrite the save. All info writes (`SaveSlots.merge_info`, including thumbnail poses) refresh the keys from the save header; rename, copy, repair, and backup restore preserve them. Cards show a localized `Pack <id> <version>` / `Pack <id>` (`Paket ...`) badge from the sidecar only, or `—` when absent/invalid; the a11y description appends the same badge. EN/DE keys live under `base.ui.menu.slots.*` (`pack_badge`, `pack_badge_no_version`, `export.column.pack`, `export.missing.pack`). Contract: `SAVE_PACK_BADGE status=ok checks=67 base=1 live=1 version=1 checksum=1 omit=1 refresh=1 invalid=1 copy=1 repair=1 restore=1 picker=1 missing=1 export=1 i18n=1 pseudo=1 a11y=1 readonly=1` plus `SAVE_PACK_BADGE_SMOKE OK ...` via two identical runs of `scripts/smoke_save_pack_badge.sh` (registered standalone UI smoke).
- Choosing a slot sets `AppState.selected_slot`, sets `resume_requested`, and opens `world_placement.tscn`.
- One readable slot keeps the one-click Continue path. Slot 1 still falls back to the legacy `world.json` when `slot-1.json` is absent.
- `--menu-slots-smoke` uses an isolated directory and covers rename (trim + 24-character clamp + unchanged save bytes), delete cancel/confirm, corrupt-slot deletion, the sidecar, EN/DE, and a11y, plus the sort control and rename-after-sort; it prints `MAIN_MENU_SLOTS status=ok checks=68 slots=3 readable=1` and `SLOT_SORT status=ok name=1 population=1 age=1 saved=1 missing=1 persist=1`. Duplicate has its own two-run contract: `MAIN_MENU_SLOTS_COPY status=ok checks=18 copied=1 full=1`, via `scripts/smoke_main_menu_slots_copy.sh`.
- The picker footer adds focusable **Copy** and **Export TSV** actions after **Repair previews** (before **Cancel**), preserving the existing search ⇄ sort ⇄ rows ⇄ footer ring. Both read the unfiltered three-slot model in fixed slot order independent of active search, sort, selection, and focus; `Ctrl+C` (including from the search field) copies the same table. The TSV has a localized summary line and 18 localized columns: Slot, ID, State, Name, City, Population, Day, Age, Tier, Buildings, Placements, Size (bytes), Readable, Corrupt, Thumbnail, Metadata, Pack, Missing. The Pack column is the localized content-pack badge from the display sidecar (`Pack <id> <version>` / `Pack <id>`, or `Paket ...` in German) and `—` with the localized `pack unavailable` Missing reason when absent; the picker never loads the save to obtain it. Absent, wrong-typed, or corrupt fields render `—` with explicit localized Missing reasons (never fabricated zeroes); no wall-clock stamp or save bytes are exported, and standard TSV quoting covers tabs, newlines, carriage returns, and quotes. Copy records the exact text and reports the unavailable clipboard honestly when headless; Export writes atomically through `.tmp` + rename to `user://exports/save_slots.tsv` (injectable directory/bounds, 1,024-row / 1 MiB caps) and refuses closed, hidden, empty, unavailable, oversized, or IO-failed writes without touching any save, sidecar, or preview. Status and polite live/a11y text stay bounded, EN/DE/pseudo labels and columns are localized, and the read-only contract is `SAVE_SLOTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 search=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` plus `SAVE_SLOTS_EXPORT_SMOKE OK ...` via two identical runs of `scripts/smoke_save_slots_export.sh`.
- `MAIN_MENU checksum=2cf1465e` and `buttons=8` without a save are pinned; the no-save marker also witnesses `continue=1 disabled=1 newest=1 corrupt=1`.

## 5. Limits

- No continue screen beyond the slot picker, no account/cloud sync, and no resolution/quality controls; the local **Profile** row only switches per-profile settings files (saves/slots and crash reports stay global).
- Multiplayer opens the debug world client; it does not discover or start a server.
- The menu is a launcher, not an onboarding flow; tutorial copy and first-run guidance remain Phase 8 work.
- No mouse-only affordance beyond the buttons themselves; focus is keyboard/gamepad first.

### Continue summary (2026-12-06, updated 2026-12-12)

The line directly under **Continue** names the city it will load: `Riverton · 3,277 · 12 min ago` (localized name, population, and relative save age in EN/DE). It is hidden when no readable slot exists, bounded to 100 characters, mouse-ignoring, and carries a screen-reader name. The marker `MAIN_MENU_SUMMARY status=ok checks=4 named=1 multi=1` is printed by the slot smoke; `MAIN_MENU_SLOTS` reports `checks=63`.

## VSync and FPS cap (2026-12-09)

The Settings overlay persists `[display] vsync` and `[display] fps_cap` alongside the window mode. VSync applies through `DisplayServer`; the cap uses `Engine.max_fps`; both are live-previewed, saved together, and restored by Cancel. Headless runs treat both as no-ops. `MENU_VSYNC status=ok checks=21 vsync=1 cap=1 cancel=1` is the contract (`scripts/smoke_vsync_settings.sh`), and the audio-only save path preserves all display values.

## UI scale (2026-12-09)

The Settings overlay persists `[display] ui_scale` at 100/125/150/200%. Applying it
sets the root window's `content_scale_factor`, so menus, HUD, and the 3D view
scale together in logical units. The value is live-previewed, saved with the
other display settings, restored by Cancel, and sanitized to 100% for unknown
values. Audio-only saves preserve it. `MENU_UI_SCALE status=ok checks=14
scale=1 cancel=1` is the contract (`scripts/smoke_ui_scale.sh`).
## Pause restart (2026-12-09)

The in-game pause overlay lists Resume, Save Now, **Save As…**, **Restart City**, Save to slot N, Main Menu, Quit, and the audio row. Restart City opens a modal confirmation inside the overlay; Cancel is focused first and keeps the current campaign, while Restart reloads `world_placement.tscn` as a fresh New City campaign. The slot files are not modified until the next save. `PAUSE_MENU status=ok checks=41 a11y=1 focus=1 pad=1` pins the row, confirmation focus, cancel, the unchanged audio contract, a polite open announcement, a closed forward/reverse Tab ring, a closed D-pad cycle, labelled panel/rows, and a disabled **Settings** row that points at the Main Menu overlay.

**Save As…** opens a second in-panel dialog with three slot rows (name, `Pop n · Day n`, and `Occupied`/`Empty`), a name field, Save, and Cancel. A free slot writes immediately; an occupied slot raises an inline overwrite confirmation whose default focus is Cancel. Cancel and Esc write nothing, and focus returns to the Save As row. The world still owns the write through `godot/save_slots.gd`, so the picker and the dialog share the same sidecar shape. Marker: `SAVE_AS status=ok checks=61 empty=1 occupied=1 confirm=1 cancel=1 focus=1`.

## Camera sensitivity and invert (2026-12-09)

Settings persists `[input] sensitivity` (0.25–3.0, step 0.05) and `invert_y` in
`user://settings.cfg`. The Settings overlay shows a live slider and an On/Off
row; Save persists both, Cancel restores the snapshot and re-applies it, and
audio/display-only saves preserve them. The editor/architect camera reads the
shared `CameraLook` mapping (`godot/camera_look.gd`), so a 1.0x setting matches
the old fixed feel exactly. `MENU_CAMERA status=ok checks=14 sensitivity=1
invert=1 cancel=1` is the contract (`scripts/smoke_camera_settings.sh`).

## Reset defaults (2026-12-09)

The Settings overlay has a **Reset defaults** button before Cancel. It restores
every value in the live preview (audio, window, VSync, FPS cap, UI scale,
camera sensitivity, invert Y) and shows a short confirmation. Nothing is
written until **Save**; **Cancel** still restores the snapshot taken when the
overlay opened. `MENU_RESET status=ok checks=7 reset=1 cancel=1` is the contract
(`scripts/smoke_settings_reset.sh`).

## Settings rows Copy / Export TSV (2026-12-21)

The Settings overlay adds read-only **Copy** and **Export TSV** actions after **Rebind gamepad buttons**. They export all 29 modeled settings rows (display, audio, input, language, accessibility, notifications, gameplay, privacy) in fixed canonical section/key order with localized summary lines and 10 columns (`Section`, `Key`, `Label`, `Value`, `Default`, `Override`, `Disabled`, `Focusable`, `Reason`, `Missing`), standard TSV escaping, and explicit `—` plus localized Missing reasons for absent or invalid values. Copy records the exact text and reports the unavailable headless clipboard honestly; Export writes only atomic `user://exports/settings.tsv` through a `.tmp` sibling plus rename with 1,024-row / 1 MiB caps. The table is independent of search, scroll, focus, locale UI state, and payload order; the pair joins the closed keyboard/pad ring (Left/Right switch, Enter/Space/A/click, `Ctrl+C`) and never writes or mutates settings, controls, live statics, or bindings. Contract: `SETTINGS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 search=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` + `SETTINGS_EXPORT_SMOKE OK ...` (`scripts/smoke_settings_export.sh`; docs/102 §2.3).

## Corrupt-save recovery (2026-12-10)

A corrupt slot with a readable `<path>.bak` adds a conditional **Restore Backup**
row after Continue; the normal eight-button menu and its `2cf1465e` checksum are
unchanged when no recovery is available. Confirming copies the unreadable file
to `.corrupt`, restores the backup atomically, and re-probes before Continue.
`SAVE_RECOVERY status=ok checks=13 restored=1 cancel=1`.

## 150% layout contract (2026-12-10)

The Settings overlay lives inside a vertical ScrollContainer, so all eleven
rows stay reachable when the logical viewport is small. The headless contract
sets a 1280×720 window at `content_scale_factor=1.5` (logical 853×480) and
runs the same row/scroll/button checks three times: EN, DE, and a **pseudo
long-text** pass built from `scripts/check_pseudo_locale.py` (no second
generator). It also asserts the longest settings string stays within 120
characters. Marker `LAYOUT_150 status=ok checks=14 en=ok de=ok pseudo=ok
scale=1.5` (`scripts/smoke_layout_150.sh`).

## 200% layout contract (2026-12-23)

The UI-scale setting ships 100/125/150/200%, matching [[13 - Art Direction]]'s
scalable-text target. The 200% probe applies the real 200% option and re-runs
the long-text contract:
the main menu at 1280×720 (logical 640×360) covers EN/DE/pseudo labels, the
Settings scroll extent, and the action buttons, and the real world scene at
1920×1080 (logical 960×540) audits the HUD, the F1 dashboard, and the pause
overlay for controls outside the viewport or text squeezed below its minimum
size. Markers `LAYOUT_200 status=ok checks=14 en=ok de=ok pseudo=ok scale=2.0`
and `LAYOUT_200_WORLD status=ok checks=10 hud=1 pause=1 dashboard=1 en=1 de=1
pseudo=1 readonly=1` (`scripts/smoke_layout_200.sh`). The HUD bottom strip
pins its side stacks to the viewport edges and shrinks the pad strip when the
logical width is below 1448 px, and the pause column scrolls on short
viewports; both changes are no-ops at their authored sizes.

## Movement key schemes (2026-12-10)

Settings offers a **Movement keys** choice of WASD or arrow keys. It lives in
`user://input_bindings.cfg` (separate from `settings.cfg`), applies to the
editor and world cameras, previews live, restores on Cancel, and resets to WASD
with **Reset defaults**. Per-action keyboard rebinding (`Rebind actions`,
including the four time controls) and gamepad button rebinding (`Rebind
gamepad buttons`) ship in the same file; see
[[102 - Settings and Accessibility]]. `MENU_KEYBINDS status=ok checks=11 scheme=1 cancel=1`
(`scripts/smoke_keybinds.sh`).

## Color modes (2026-12-10)

Settings offers a **Color mode** choice: Off, High contrast, Protanopia,
Deuteranopia, or Tritanopia. `off` returns the shipped menu and editor colors
unchanged; the other modes swap the five semantic roles (accent, error,
success, warning, selection) and the editor accent/ghost/selection tones. The
choice persists as `[accessibility] color_mode` in `settings.cfg`, previews
live, restores on Cancel, and resets to Off with **Reset defaults**. The 3D
volume material palette is not remapped yet. `MENU_COLOR_MODE status=ok
checks=19 mode=1 cancel=1` (`scripts/smoke_color_mode.sh`).

## Autosave interval (2026-12-10)

Settings offers **Autosave**: Off, 30 seconds (default, the cadence shipped
before the setting existed), 5 minutes, or 15 minutes. It persists as
`[gameplay] autosave_seconds` in `settings.cfg` and is read once when a world
loads, so a change applies to the next load rather than hot-swapping the timer.
Off disables the periodic write; manual saves are unaffected.
`MENU_AUTOSAVE status=ok checks=16 choice=1 cancel=1`
(`scripts/smoke_autosave.sh`).

## Reduced motion (2026-12-10)

Settings offers **Reduced motion** (On/Off, default Off). On snaps the campaign
intro dolly, the settlement-follow weight, and the Mayor camera easing to their
final pose instead of interpolating. It persists as
`[accessibility] reduced_motion` in `settings.cfg`, previews live, restores on
Cancel, and resets to Off. UI transitions opt in through `godot/ui_motion.gd`:
the pause menu, its Save As and restart dialogs, and the campaign panel reveal
are instant when On and capped at 150 ms when Off. The main menu itself stays unanimated.
`MENU_REDUCED_MOTION status=ok checks=16 motion=1 cancel=1`
`REDUCED_MOTION_UI status=ok checks=66 pause=1 dialog=1 campaign=1 instant=1 focus=1`
(`scripts/smoke_reduced_motion.sh`, `scripts/smoke_reduced_motion_ui.sh`).

## Movement key capture (2026-12-12)

**Rebind movement keys** in Settings captures Forward → Back → Left → Right in
order. Reserved menu keys (Escape/Enter/Tab) and keys already used by another
movement action are refused with an inline message; Escape cancels the whole
sequence. A completed capture selects the **Custom** scheme and persists all
four keys in `user://input_bindings.cfg`; Settings Cancel restores the
pre-capture snapshot and Reset defaults returns to WASD.
`MENU_KEYCAPTURE status=ok checks=17 captured=1 conflict=1 cancel=1`
(`scripts/smoke_keybinds.sh`). Movement capture sequences only the four
movement actions; the separate **Rebind actions** and **Rebind gamepad
buttons** rows cover non-movement keyboard keys and pad buttons.

## Gamepad button rebind (2026-12-28)

Settings adds **Rebind gamepad buttons** beside **Rebind actions**. Nine pad
rows capture one pressed gamepad button (stick motion never binds; Esc/B or
the deterministic 8 s delta timeout cancels), refuse duplicates in a shared
context and reserved B/D-pad/L3/Guide, and persist under `[pad_actions]` in
the profile's `input_bindings.cfg` with defaults matching the shipped
world/editor controls (`A/X/MISC5/RB/Y/RB/R3/Back/Start`; editor Snap and
world Detail share RB across disjoint contexts). Reset restores defaults,
old files without the section load defaults, and profiles stay isolated. The
world and editor read the live map on the next press, controls overlay/help
Pad columns follow it, and no save or checksum changes. `GAMEPAD_REBIND
status=ok checks=<n> default=1 capture=1 persist=1 conflict=1 cancel=1 reset=1
live=1 overlay=1 isolate=1 readonly=1 i18n=1` (`scripts/smoke_gamepad_rebind.sh`).

## First-run objective card (2026-12-12)

After the controls onboarding, a fresh editor profile shows a dismissible card
with three checklist rows: **Place a blueprint**, **Build it**, and **Move a
resident in**. Rows read the editor's own counters; a counter the editor does
not track stays unchecked rather than being guessed, and a met row stays met
across reloads. **Dismiss** writes `objective_card_dismissed=true` under
`[onboarding]` in `user://onboarding.cfg` (profile-scoped for a named
profile), so the card does not return on reload; **Help → Show objectives**
reopens it. The `[objectives]` section stores completed row ids and the
Minimise/Expand choice. **Help → Reset objectives** clears that state and
re-arms the card, asking for confirmation only when a step was completed. The
card is a passive overlay: it never pauses the tree, edits the volume, or adds
undo history, and its fade goes through `UiMotion` so Reduced motion makes it
instant. Keyboard/gamepad: Tab/Left/Right reach Minimise, Copy, Export TSV,
and Dismiss, Enter/Space or `ui_accept` activates the focused button, Esc and
`ui_cancel` dismiss. `OBJECTIVE_CARD status=ok checks=39 rows=3 dismiss=1
reopen=1 persist=1 complete=1 reset=1 first=1` (`scripts/smoke_objective_card.sh`).

The card also carries focusable **Copy** and **Export TSV** actions (ring:
Minimise → Copy → Export TSV → Dismiss). The TSV covers all three modeled rows
in fixed order regardless of expand/minimise, focus, or locale: Order, ID,
Title, Description, State, Completed, Revealed, Current, Target, Hint, Missing,
Reason. The header is localized; a field the model cannot render becomes `—`
plus a localized Missing reason; tabs/newlines/quotes/backslashes are escaped.
Export writes `user://exports/objective_card.tsv` atomically (`.tmp` + rename)
under 1,024-row / 1 MiB caps with refusal; Copy goes through the headless
clipboard seam. Both actions are read-only and never touch campaign progress.
`OBJECTIVE_CARD_EXPORT status=ok checks=49 copy=1 export=1 full=1 escape=1
absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`
(`scripts/smoke_objective_card_export.sh`).

## Main-menu profile picker (2026-12-18)

The main menu adds a standalone **Profile: `<id>`** row just before **Settings**. It is not in the base `ITEMS` list, so the pinned `buttons=8` and `checksum=2cf1465e` contract stays unchanged, but it joins the vertical focus chain and carries the shared visible ring, a localized hint, and bounded screen-reader name/description. **Enter/A** opens the Profile overlay; **Esc/B** closes it and returns focus to the row. The overlay shows the active profile, the sorted available list (`default` plus valid directories under `user://profiles/<id>`), a **Next profile** cycle button, **Next delete target** / **Delete profile** controls with a target label and disabled-reason note, a `New profile name` bounded field (`max_length=32`), **Create profile**, and **Close**. All controls are reachable by Tab/D-pad, wrap in a closed ring, and open instantly under Reduced motion; the status line is a polite live region. The panel scrolls like Settings at 150% UI scale and long pseudo strings.

Selecting or creating a profile writes only `user://profile.cfg` atomically through `.tmp` → rename, updates main-menu Settings to that profile's paths/values immediately, and is used by later scene launches/restarts. Settings, saves, and blueprints are never copied or rewritten; a newly created profile's directory stays lazy until its first save. Creation trims outer whitespace, lowercases, and applies the same `[a-z0-9_-]{1,32}` rule as `Profile.sanitize`; empty/invalid/over-long names refuse with a localized hint and an existing name selects that profile. A malformed, wrong-type, or future-version preference file falls back to `default`. Explicit `--profile` or non-empty `TOWNSMITH_PROFILE` keeps precedence: the picker shows the profile as locked, disables cycle/name/create/delete, and refuses changes without overwriting the saved preference. Deleting an inactive named profile opens a confirmation modal with **Cancel** focused by default; Cancel/`Esc`/pad `B` restore focus to **Delete profile** without removing anything, while Confirm removes only `user://profiles/<id>` recursively via `Profile.delete_profile(id)` (unlinking nested symlinks without traversing external targets), refreshes the list, leaves the active profile and `user://profile.cfg` unchanged, resets the delete target to `default`, and focuses the delete target cycle. `default`, the active profile, invalid/traversal-like ids, and non-directories are refused; a missing directory is clean and idempotent; switching active away first makes a named profile deletable. EN/DE labels differ and all profile strings stay within the 120-character pseudo bound. Contracts: `PROFILE_PICKER status=ok checks=22 show=1 cycle=1 create=1 sanitize=1 persist=1 override=1 isolated=1 pad=1 i18n=1`, `PROFILE_DELETE status=ok checks=39 confirm=1 refuse=1 remove=1 refresh=1 pad=1 i18n=1` + `PROFILE_PICKER_SMOKE OK` (`scripts/smoke_profile_picker.sh`); docs/102 §1.

## Sound cues (2026-12-28)

The menu and pause overlay expose **Sound cues** (On/Off, default On) beside the audio rows. The choice is stored per profile as `[audio] sound_cues` in `settings.cfg`; old files without the key load On, Cancel restores the opening value, and Reset defaults restores On. Preview and Save gate playback immediately through the shared `MenuSettings.apply_sound_cues`/`SoundCues` path; Master volume 0 or Mute always produces zero streams. `godot/sound_cues.gd` synthesizes eight deterministic mono 16-bit PCM cues at runtime (22,050 Hz, under 0.4 s) with no external audio assets and owns one AudioStreamPlayer; a world owns one shared node, reused by its pause overlay. UI focus/confirm/cancel cues still play from the pause overlay while paused; world cues are suppressed while paused, time-frozen, or in photo mode. Keyboard/pad reach the row, EN/DE copy stays bounded, and Reduced motion adds no new motion path. Headless contract: `SOUND_CUES status=ok checks=<n> synth=1 ui=1 place=1 error=1 completion=1 mute=1 off=1 persist=1 pause=1 readonly=1 pad=1 i18n=1` (`scripts/smoke_sound_cues.sh`); docs/100 B-138, docs/102 §3.
