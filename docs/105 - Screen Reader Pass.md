---
title: Screen Reader Pass
project: Townsmith
status: active
updated: 2026-12-23
tags:
  - townsmith
  - accessibility
  - qa
---

# 105 — Screen Reader Pass

> [!summary]
> A manual procedure for checking real screen-reader output on the shipped M0 surfaces, plus the current inventory of what the headless a11y contracts already assert. The contracts prove names, descriptions, live modes, focus order, bounds, and pad reachability; they cannot prove what a platform screen reader actually speaks. This note complements [[102 - Settings and Accessibility]], not replaces it.

> [!warning] Status: the recorded human pass is still pending
> As of 2026-12-22 no recorded human screen-reader pass exists for the surfaces below. Every inventory row is **Pending**, and [[101 - Phase 8 Release Readiness]] still lists the recorded platform screen-reader pass as remaining (its Screen-reader contracts row is **Partial**). Automated markers are headless semantics, not a person listening. Mark a surface **Recorded** only after attaching the recording/log and the environment block from §6.

## 1. Setup

- **Linux:** Orca 46+ with Speech Dispatcher (or a desktop screen reader of choice).
- **Windows:** NVDA 2025+ (primary) and Narrator as a second opinion.
- Start with `./run.sh` and the EN locale; repeat key screens in DE.
- Log the screen reader version, OS, display scaling, and whether UI scale is 100/125/150/200%.

Report a defect when: a control is silent, the name is a raw key (`base.ui...`), the description is stale after a value change, focus jumps outside the intended surface, a live region never announces, or two controls have identical indistinguishable names.

## 2. How to read the inventory

- **Pending** means no recorded human screen-reader pass exists for that surface. A headless marker never changes it.
- `<n>`, `<8 hex>`, and similar placeholders stand for values the named smoke pins in its own regex. This note never repeats a check count that was not produced by a command; run the script for the current number.
- The marker text is the contract tail the script enforces (`status=ok` plus its named flags). A marker missing from a run is a failure even if every other line passed.
- `pad=1` means the contract covers gamepad reachability; a dedicated `*_GAMEPAD` marker means a separate deterministic pad walk.
- A bound flag (`bounds=1`) or an `A11Y` marker means the smoke asserted accessibility names/descriptions, not that a screen reader spoke them.

## 3. Surface inventory

### 3.1 Shell and HUD

| Surface | Screen-reader semantics (names/descriptions/live regions) | Automated evidence (smoke script + exact marker) | Manual status |
|---|---|---|---|
| Main menu and slot picker entry | Menu buttons carry names and hints; **Continue** is disabled while empty with a `No saved city yet` description and is skipped by focus; focus starts on **New City**. Slot cards announce city, day, population, and save date. | `MAIN_MENU_A11Y status=ok checks=<n>`<br>`MAIN_MENU status=ok buttons=8 focus=new_city checks=<n> checksum=<8 hex> continue=1 disabled=1 newest=1 corrupt=1`<br>`MAIN_MENU_SLOTS status=ok checks=<n> slots=3 readable=1`<br>`MAIN_MENU_SUMMARY status=ok checks=<n> named=1 multi=1`<br>`MAIN_MENU_SLOTS_COPY status=ok checks=<n> copied=1 full=1`<br>(`scripts/smoke_main_menu.sh`, `scripts/smoke_main_menu_slots.sh`, `scripts/smoke_main_menu_slots_copy.sh`) | Pending |
| HUD time cluster (D-021) | Clock is named but deliberately silent (`accessibility_live = off`) because it ticks every frame; the paused banner and authority line are polite; a 1×1 transparent polite announcement label carries action results; Pause, 1×/2×/4×, and the vote button are named and described. | `TIME_CONTROLS status=ok checks=<n> pause=1 rate=1 focus=1 edit=1 frozen=1 server=1 vote=1`<br>`TIME_REBIND status=ok checks=<n> default=1 capture=1 conflict=1 pause=1 speed1=1 speed2=1 speed4=1 persist=1 reset=1 export=1 controls=1 pad=1 i18n=1`<br>(`scripts/smoke_time_controls.sh`, `scripts/smoke_time_rebind.sh`) | Pending |
| Toast live region | One 1×1, zero-alpha, focusless, pointerless live region. Polite for informational/completion lines and assertive for errors by default; the **Assertive** setting makes every line assertive and **Off** clears/queues nothing. Ordered queue with a 2 s hold, 2 s identical-text dedupe, and no dropped items. | `TOAST_A11Y status=ok checks=<n> polite=1 assertive=1 queue=1 dedupe=1 hidden=1 toggle=1 bench=1`<br>`A11Y_VERBOSITY status=ok checks=<n> minimal=1 normal=1 verbose=1 persist=1 off=1 pad=1 i18n=1`<br>`TOAST_PREFS status=ok checks=<n> banner=1 history=1 off=1 errors=1 persist=1 apply=1 pad=1`<br>(`scripts/smoke_toast_a11y.sh`, `scripts/smoke_toast_prefs.sh`) | Pending |
| World HUD, chips, dashboard shell, toast and panel switching | HUD, dashboard, chips, toast, and panel switching share the focus model; EN/DE labels and RTL mirroring keep layout and control order; the pad chain is covered. | `RTL_WORLD_HUD status=ok checks=<n> hud=1 dashboard=1 chips=1 toast=1 panel=1 switch=1 pad=1 layout=1 readonly=1 i18n=1`<br>(`scripts/smoke_rtl_world_hud.sh`) | Pending |
| Performance HUD | Non-interactive overlay; toggle, persistence, throttling, and detail-page cycling with EN/DE text. | `PERF_HUD status=ok checks=<n> toggle=1 persist=1 throttle=1 noninteractive=1 bench=1`<br>`PERF_HUD_DETAIL status=ok checks=<n> page=1 cycle=1 render=1 world=1 city=1 dash=1 i18n=1`<br>(`scripts/smoke_perf_hud.sh`) | Pending |
| Event countdown HUD line | The HUD countdown line has a zero-alpha polite a11y proxy with the same next/active event text; markers stay presentation-only. | `EVENT_MARKERS status=ok checks=<n> upcoming=1 active=1 countdown=1 clear=1 persist=1 pad=1 i18n=1`<br>(`scripts/smoke_event_markers.sh`) | Pending |

### 3.2 Dashboard-wide sections

| Surface | Screen-reader semantics (names/descriptions/live regions) | Automated evidence (smoke script + exact marker) | Manual status |
|---|---|---|---|
| Sections quick-jump index (F1) | Focusable rows in real top-to-bottom order; jumps and refusals announce politely through a bounded live label; disabled rows keep a localized reason; Copy/Export actions are named and described. | `DASHBOARD_INDEX status=ok checks=<n> open=1 jump=1 wrap=1 missing=1 pad=1 readonly=1 i18n=1`<br>`DASHBOARD_INDEX_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_dashboard_index.sh`, `scripts/smoke_dashboard_index_export.sh`) | Pending |
| Settlements section and detail block | Settlement rows and the detail block are focusable; membership is a read-only summary; the three hidden list/detail/status proxies are labelled and polite; the pad ring follows the dashboard. | `DASHBOARD_SETTLEMENT_A11Y status=ok checks=<n>` plus `dashboard=ok`, `settlement_select=ok`, `settlement_detail=ok`<br>(`scripts/smoke_world_scene.sh`) | Pending |
| Advisor actions, dismissals, history, and mutes | Advisor rows are named/described with 80/160-character caps; the live region is polite; a row without a concrete target stays focusable but disabled with `—`; history and mutes are bounded lists with pad focus. | `ADVISOR_ACTIONS status=ok checks=<n> rows=1 act=1 focus=1 missing=1 readonly=1 pad=1 i18n=1`<br>`ADVISOR_DISMISS status=ok checks=<n> dismiss=1 isolate=1 rearm=1 focus=1 pad=1 i18n=1`<br>`ADVISOR_HISTORY status=ok checks=<n> persist=1 reload=1 isolate=1 history=1 rearm=1 clear=1 pad=1 i18n=1`<br>`ADVISOR_MUTE status=ok checks=<n> mute=1 persist=1 reload=1 isolate=1 history=1 clear=1 pad=1 i18n=1`<br>`ADVISOR_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_advisor_actions.sh`, `scripts/smoke_advisor_export.sh`) | Pending |
| Construction queue and completion announcements | Queue rows are named/described; reveal and camera jump announce politely; completion lines go once through the toast live region, never a second announcer. Photo-mode hiding, pad jump, and Reduced-motion instant jump are covered. | `CONSTRUCTION_QUEUE status=ok checks=<n> rows=1 order=1 stalled=1 cap=1 jump=1 empty=1 photo=1 pad=1 readonly=1 i18n=1`<br>`CONSTRUCTION_ETA status=ok checks=<n> active=1 stalled=1 unknown=1 duration=1 i18n=1 readonly=1`<br>`CONSTRUCTION_FILTER status=ok checks=<n> all=1 active=1 stalled=1 empty=1 count=1 focus=1 pad=1 i18n=1 readonly=1`<br>`CONSTRUCTION_SORT status=ok checks=<n> default=1 id=1 eta=1 phase=1 filters=1 cap=1 focus=1 pad=1 empty=1 i18n=1 readonly=1`<br>`CONSTRUCTION_QUEUE_EXPORT status=ok checks=<n> copy=1 export=1 schema=1 filter=1 escape=1 absent=1 refuse=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>`CONSTRUCTION_A11Y status=ok checks=<n> single=1 batch=1 pref=1 dup=0 i18n=1`<br>`CONSTRUCTION_A11Y_GROUP status=ok checks=<n> split=1 mixed=1 order=1 bounded=1 i18n=1`<br>(`scripts/smoke_construction_queue*.sh`, `scripts/smoke_construction_a11y.sh`) | Pending |
| Service staffing | Focusable kind rows and per-site lines; bounded polite live announcements; a populated shortage warns once per signature; pad and EN/DE covered. | `SERVICE_STAFFING status=ok checks=<n> staffed=1 short=1 empty=1 missing=1 warn=1 dedupe=1 readonly=1 pad=1 i18n=1`<br>`SERVICE_STAFFING_FILTER status=ok checks=<n> all=1 staffed=1 short=1 empty=1 counts=1 nomatch=1 focus=1 pad=1 i18n=1 readonly=1`<br>`SERVICE_STAFFING_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_service_staffing*.sh`) | Pending |
| City events summary | Focusable rows open the events calendar; reveal announces politely; empty state is named; photo hiding and pad focus are covered. | `EVENTS_SUMMARY status=ok checks=<n> active=1 upcoming=1 order=1 empty=1 countdown=1 pad=1 readonly=1 i18n=1`<br>`EVENTS_SUMMARY_EFFECTS status=ok checks=<n> attendance=1 revenue=1 happiness=1 days=1 fallback=1 pad=1 i18n=1`<br>`EVENTS_SUMMARY_EXPORT status=ok checks=<n> copy=1 export=1 order=1 cap=1 escape=1 refuse=1 focus=1 i18n=1`<br>(`scripts/smoke_events_summary.sh`, `scripts/smoke_events_summary_export.sh`) | Pending |

### 3.3 Pause menu and modals

| Surface | Screen-reader semantics (names/descriptions/live regions) | Automated evidence (smoke script + exact marker) | Manual status |
|---|---|---|---|
| Pause menu | The pause buttons plus volume, autosave cadence, mute, sound cues, edge scroll, and zoom-to-cursor form a closed focus ring; status is a polite live region; focus is restored on close; pad reachable. | `PAUSE_MENU status=ok checks=<n> a11y=1 focus=1 pad=1`<br>`PAUSE_MENU_SETTINGS status=ok checks=<n>`<br>`PAUSE_NEW_CITY status=ok checks=<n> button=1 cancel=1 confirm=1 focus=1 i18n=1`<br>(`scripts/smoke_pause_menu.sh`) | Pending |
| Quit-to-main-menu confirmation | Cancel-first modal that names unsaved loss when the world is dirty; focus is trapped; pad works; instant under Reduced motion. | `QUIT_CONFIRM status=ok checks=<n> cancel=1 confirm=1 dirty=1 focus=1 pad=1 instant=1`<br>(`scripts/smoke_quit_confirm.sh`) | Pending |
| Save As dialog | Empty/occupied slot rows are named; confirm/cancel keep focus; the dialog is a separate modal focus surface inside the pause overlay. | `SAVE_AS status=ok checks=<n> empty=1 occupied=1 confirm=1 cancel=1 focus=1`<br>(`scripts/smoke_save_as.sh`) | Pending |
| Report a problem | The bundle dialog is pad reachable; consent checkbox, bounds, redaction, and a stable manifest are covered. | `BUG_BUNDLE status=ok checks=<n> write=1 manifest=1 redact=1 consent=1 bounds=1 pad=1 stable=1`<br>(`scripts/smoke_bug_bundle.sh`) | Pending |
| Reduced-motion UI transitions | Pause, dialog, and campaign transitions snap to their final state while focus still lands; no tween is required. | `REDUCED_MOTION_UI status=ok checks=<n> pause=1 dialog=1 campaign=1 instant=1 focus=1`<br>(`scripts/smoke_reduced_motion_ui.sh`) | Pending |
| Controls help and pause Controls overlay | Full generated row list; filter announces a polite count/no-match; Copy/Export are named; closed ring filter → Clear → Copy → Export → root; Esc/B returns focus to the **Controls** row; pad covered. | `CONTROLS_HELP status=ok checks=<n> rows=<n>`<br>`CONTROLS_OVERLAY status=ok checks=<n> actions=<n> rebind=1 groups=<n> pad=1 scroll=1 focus=1`<br>`CONTROLS_FILTER status=ok checks=<n> label=1 id=1 key=1 group=1 empty=1 clear=1 focus=1 pad=1 i18n=1`<br>`CONTROLS_COPY_EXPORT status=ok checks=<n> copy=1 export=1 filter=1 empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1`<br>(`scripts/smoke_controls_help.sh`, `scripts/smoke_controls_overlay.sh`, `scripts/smoke_controls_filter.sh`, `scripts/smoke_controls_copy_export.sh`) | Pending |
| Settings overlay (main menu and pause) | Every row has a name, bounded description, and current value; search announces politely; disabled rows explain themselves; import/export controls are named; Cancel restores the opening snapshot and Esc/B returns focus to the opener; instant under Reduced motion. | `MENU_SETTINGS status=ok checks=<n> open=1 cancel=1 persist=1 disabled=1 focus=1 language=1 instant=1`<br>`SETTINGS_SEARCH status=ok checks=<n> label=1 desc=1 option=1 action=1 pending=1 nomatch=1 reopen=1 reset=1 clear=1 keys=1 focus=1 pad=1 save=1 cancel=1 i18n=1 layout=1 nowrite=1`<br>`SETTINGS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 search=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>`SETTINGS_EXPORT_IMPORT status=ok checks=<n> export=1 import=1 confirm=1 cancel=1 checksum=1 refuse=1 preserve=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_menu_settings.sh`, `scripts/smoke_settings_search.sh`, `scripts/smoke_settings_export.sh`, `scripts/smoke_settings_export_import.sh`) | Pending |
| Keybind import picker | Cancel is focused by default; valid and invalid rows are distinguished; Esc/B closes only the picker and restores focus to **Import**; rows and Cancel form a closed ring; bounded EN/DE. | `KEYBIND_IMPORT_PICKER status=ok checks=<n> list=1 select=1 cancel=1 invalid=1 focus=1 pad=1 i18n=1`<br>(`scripts/smoke_keybind_import_picker.sh`) | Pending |
| Achievements modal | Polite live region, bounded 120-character names, pad ring, Esc/B closes without pausing; sort, filter, and export rows are named. | `ACHIEVEMENTS status=ok checks=<n> earn=1 claim=1 locked=1 persist=1 pad=1 i18n=1`<br>`ACHIEVEMENTS_SORT status=ok checks=<n> default=1 name=1 progress=1 status=1 filter=1 tie=1 persist=1 focus=1 pad=1 i18n=1 readonly=1`<br>`ACHIEVEMENTS_FILTER status=ok checks=<n> counts=1 filters=1 nomatch=1 empty=1 keyboard=1 pad=1 focus=1 claim=1 i18n=1 readonly=1`<br>`ACHIEVEMENTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 filter=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_achievements*.sh`) | Pending |

### 3.4 Wave 95-98 Copy/Export panels and sort rows

The rows below are the recent UI wave that added deterministic sort modes and focusable **Copy** / **Export TSV** actions. Each smoke asserts the panel's a11y names/descriptions, bounded live text, focus/pad routing, and read-only behavior alongside the marker.

| Surface | Screen-reader semantics (names/descriptions/live regions) | Automated evidence (smoke script + exact marker) | Manual status |
|---|---|---|---|
| Time vote | Title, clock/pause state, question, initiator, tally, window, cooldown, five buttons, and status/error are named/described; state/result and tally are polite, the error line is assertive, and the clock stays silent because it ticks. | `TIME_VOTE_A11Y status=ok checks=<n>`<br>`TIME_VOTE_UI mode=synthetic status=ok cases=<n> checks=<n> commands=5 errors=0 checksum=<8 hex>`<br>`TIME_VOTE_COPY status=ok checks=<n> copy=1 full=1 empty=1 focus=1 pad=1 i18n=1 readonly=1`<br>`TIME_VOTE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_time_vote_ui.sh`, `scripts/smoke_time_vote_copy.sh`, `scripts/smoke_time_vote_export.sh`) | Pending |
| Settlement screen | List and detail are polite; errors/rejections are assertive; the modal traps focus and Esc returns to the detail; paging, rows, actions, destructive confirmation, and stale-revision retry are covered; pad walk. | `SETTLEMENT_SCREEN_A11Y status=ok checks=<n>`<br>`SETTLEMENT_SCREEN_FOCUS group=rows tab=paging shift=ok arrows=ok modal=trap esc=detail`<br>`SETTLEMENT_SCREEN_GAMEPAD status=ok checks=<n>`<br>`SETTLEMENT_SCREEN_CONFIRM status=ok checks=<n>`<br>`SETTLEMENT_SCREEN_STALE status=ok checks=<n>`<br>`SETTLEMENT_SCREEN_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>`SETTLEMENT_SCREEN_CONNECTED status=ok settlements=1 players=2 rename=1 tax=1 actions=<n> accepted=<n> rejected=<n> checksum=<16 hex>`<br>(`scripts/smoke_settlement_screen.sh`, `scripts/smoke_settlement_screen_export.sh`, `scripts/smoke_settlement_screen_connected.sh`) | Pending |
| Settlement editor (standalone) | Labelled title, picker, list, detail, and actions; polite status; deterministic pad ring. | `SETTLEMENT_EDITOR_A11Y status=ok checks=<n>`<br>`SETTLEMENT_EDITOR_PAD status=ok checks=<n>`<br>(`scripts/smoke_settlement_editor.sh`) | Pending |
| Policy editor and district policy panel | Every visible block is named/described; list/form titles are polite and errors assert; a deterministic pad ring; saved presets announce politely; preset delete is Cancel-first and restores focus; Copy/Export are named with bounds. | `POLICY_EDITOR_A11Y status=ok checks=<n>`<br>`POLICY_EDITOR_GAMEPAD status=ok checks=<n>`<br>`POLICY_PRESETS status=ok checks=<n> residential=1 commercial=1 industrial=1 balanced=1 custom=1 cancel=1 pad=1 i18n=1`<br>`POLICY_PRESETS_SAVE status=ok checks=<n> save=1 apply=1 delete=1 cancel=1 cap=1 invalid=1 persist=1 pad=1 pending=1 readonly=1 i18n=1`<br>`POLICY_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_policy_editor.sh`, `scripts/smoke_policy_presets_save.sh`, `scripts/smoke_policy_export.sh`) | Pending |
| District panel (standalone) | Every block is named/described; list, selection, empty state, and status are live (polite reads, assertive errors); pad ring; zone-mix rows are read-only; Copy/Export are bounded. | `DISTRICT_PANEL_A11Y status=ok checks=<n>`<br>`DISTRICT_PANEL_GAMEPAD status=ok checks=<n>`<br>`DISTRICT_ZONE_MIX status=ok checks=<n> rows=4 empty=1 rounding=1 sum=1 multi=1 select=1 pad=1 i18n=1 readonly=1`<br>`DISTRICT_PANEL_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_district_panel.sh`, `scripts/smoke_district_panel_export.sh`) | Pending |
| Bus line editor | Line list and name/headway/capacity/fare/schedule fields are named/described; polite live announcements; Apply/Cancel restore focus; pad; Copy/Export named; delete/duplicate confirmations instant. | `TRANSIT_LINE_EDIT status=ok checks=<n> name=1 headway=1 capacity=1 fare=1 persist=1 refuse=1 pad=1 i18n=1`<br>`BUS_LINE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 stops=1 schedule=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>`BUS_LINE_DELETE status=ok checks=<n> cancel=1 confirm=1 refund=1 refresh=1 last=1 refuse=1 focus=1 pad=1 save=1 i18n=1 motion=1`<br>`BUS_LINE_DUPLICATE status=ok checks=<n> cancel=1 confirm=1 copy=1 name=1 charge=1 refresh=1 refuse=1 focus=1 pad=1 save=1 i18n=1 motion=1`<br>(`scripts/smoke_bus_line_editor.sh`, `scripts/smoke_bus_line_export.sh`, `scripts/smoke_bus_line_delete.sh`, `scripts/smoke_bus_line_duplicate.sh`) | Pending |
| Photo gallery and metadata | Slideshow steps keep caption, grid, a11y and live text in sync; pad covered; metadata Copy/Export, copy path, and delete-all are named with bounded text and Cancel-first confirmation. | `PHOTO_GALLERY_SLIDESHOW status=ok checks=<n> next=1 prev=1 first=1 last=1 sync=1 a11y=1 pad=1 i18n=1`<br>`PHOTO_METADATA_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>`PHOTO_COPY_PATH status=ok checks=<n> copy=1 path=1 preview=1 empty=1 focus=1 pad=1 i18n=1 readonly=1`<br>`PHOTO_GALLERY_DELETE_ALL status=ok checks=<n> button=1 confirm=1 cancel=1 pad=1 empty=1 full=1 partial=1 missing=1 safety=1 cache=1 focus=1 i18n=1`<br>(`scripts/smoke_photo_gallery.sh`, `scripts/smoke_photo_metadata_export.sh`, `scripts/smoke_photo_copy_path.sh`, `scripts/smoke_photo_delete_all.sh`) | Pending |
| Save slots and slot cards | Card names include city/day/population/date; metadata age/tier/buildings append to the description with `—` fallbacks; sort is display-only; Copy/Export are locale-aware and bounded. | `SLOT_CARDS status=ok checks=<n> name=1 day=1 population=1 date=1 thumb=1 empty=1 pad=1`<br>`SLOT_METADATA status=ok checks=<n> age=1 tier=1 buildings=1 legacy=1 fallback=1 a11y=1 pad=1 i18n=1`<br>`SLOT_METADATA_WRITE status=ok checks=<n> manual=1 pause=1 async=1 save_as=1 pose=1 atomic=1 fields=1`<br>`SLOT_SORT status=ok name=1 population=1 age=1 saved=1 missing=1 persist=1`<br>`SAVE_SLOTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 search=1 sort=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_slot_cards.sh`, `scripts/smoke_main_menu_slots.sh`, `scripts/smoke_save_slots_export.sh`) | Pending |
| Settings rows Copy/Export and import | Rows are named/described with current values; missing values render `—` with a reason; import is Cancel-first, checksum-validated, and restores focus; bounded and pad reachable. | `SETTINGS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 search=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>`SETTINGS_EXPORT_IMPORT status=ok checks=<n> export=1 import=1 confirm=1 cancel=1 checksum=1 refuse=1 preserve=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_settings_export.sh`, `scripts/smoke_settings_export_import.sh`) | Pending |
| Campaign objectives | Objective title, step, progress, and hint are named with 80/160-character caps; the live region is polite; completion toasts announce once; Copy/Export are bounded. | `CAMPAIGN_PANEL status=ok checks=<n> founded=true`<br>`CAMPAIGN_PANEL_A11Y_SMOKE status=ok checks=<n>`<br>`CAMPAIGN_TOAST status=ok checks=<n>`<br>`CAMPAIGN_OBJECTIVES_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_campaign_panel.sh`, `scripts/smoke_campaign_toast.sh`, `scripts/smoke_campaign_objectives_export.sh`) | Pending |
| Mod detail | Pack detail controls are named/described; Copy/Export manifest TSV is named and bounded with focus/pad coverage. | `MOD_MANAGER_A11Y status=ok checks=<n>`<br>`MOD_MANAGER_GAMEPAD status=ok checks=<n>`<br>`MOD_DETAIL_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 readonly=1`<br>(`scripts/smoke_mod_manager.sh`, `scripts/smoke_mod_detail_export.sh`) | Pending |
| Loans and debt | Loan rows are named/described; repay confirmation is Cancel-default with focus return; live status is polite; sort and export are named and pad reachable. | `DEBT_PANEL status=ok checks=<n> rows=1 repay=1 partial=1 payoff=1 confirm=1 cancel=1 funds=1 empty=1 readonly=1 pad=1 i18n=1`<br>`LOAN_BORROW status=ok checks=<n> borrow=1 amount=1 quote=1 cancel=1 confirm=1 refuse=1 focus=1 pad=1 i18n=1 readonly=1`<br>`LOANS_SORT status=ok checks=<n> principal=1 interest=1 payoff=1 amount=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1`<br>`LOANS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_debt_panel.sh`, `scripts/smoke_loan_borrow.sh`, `scripts/smoke_loans_sort.sh`, `scripts/smoke_loans_export.sh`) | Pending |
| Maintenance | Rows are named/described; sort and export are named and pad reachable with EN/DE bounds. | `MAINTENANCE_SORT status=ok checks=<n> cost=1 condition=1 name=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1`<br>`MAINTENANCE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_maintenance_sort.sh`, `scripts/smoke_maintenance_export.sh`) | Pending |
| Season and weather | Seven focusable rows join the pad chain; expansion announces politely and is instant; wind row is read-only; sort and export are named with bounds. | `SEASON_PANEL status=ok checks=<n> season=1 effect=1 forecast=1 next=1 off=1 empty=1 readonly=1 pad=1 i18n=1`<br>`SEASON_SORT status=ok checks=<n> day=1 weather=1 intensity=1 effect=1 heat=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1`<br>`SEASON_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>`WEATHER_WIND_ROW status=ok checks=<n> direction=1 speed=1 calm=1 off=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_season_panel.sh`, `scripts/smoke_season_sort.sh`, `scripts/smoke_season_export.sh`, `scripts/smoke_weather_wind_row.sh`) | Pending |
| Research | Modal rows, search, status filter, sort, and export are named; locked rows refuse with a reason; pad and photo rules are covered. | `RESEARCH_UI status=ok checks=<n> open=1 rows=14 nav=1 locked=1 confirm=1 cancel=1 unlock=1 spend=1 pad=1 readonly=1 i18n=1 restrict=1`<br>`RESEARCH_SEARCH status=ok checks=<n> query=1 counts=1 empty=1 clear=1 keys=1 focus=1 pad=1 confirm=1 refuse=1 i18n=1 rtl=1 photo=1 readonly=1`<br>`RESEARCH_STATUS_FILTER status=ok checks=<n> all=1 available=1 completed=1 locked=1 search=1 counts=1 nomatch=1 focus=1 pad=1 i18n=1 readonly=1`<br>`RESEARCH_SORT status=ok checks=<n> name=1 status=1 cost=1 age=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1`<br>`RESEARCH_EXPORT status=ok checks=<n> copy=1 export=1 rows=1 escape=1 empty=1 bounds=1 focus=1 pad=1 filter=1 i18n=1 readonly=1`<br>(`scripts/smoke_research_ui.sh`, `scripts/smoke_research_search.sh`, `scripts/smoke_research_status_filter.sh`, `scripts/smoke_research_sort.sh`, `scripts/smoke_research_export.sh`) | Pending |
| Data table (`Ctrl+T`) | Each focused cell announces its row label, column header, and value through a zero-alpha polite live region; filter, sort, Copy, Export, and Close are named; pad covered. | `DATA_TABLE status=ok checks=<n> empty=1 rows=1 nav=1 copy=1 pad=1 i18n=1 bench=1`<br>`DATA_TABLE_EXPORT status=ok checks=<n> copy=1 export=1 header=1 escape=1 empty=1 pad=1 i18n=1`<br>`DATA_TABLE_FILTER status=ok checks=<n> match=1 nav=1 nomatch=1 empty=1 clear=1 copy=1 export=1 typed=1 pad=1 focus=1 i18n=1 bounds=1 readonly=1`<br>`DATA_TABLE_SORT status=ok checks=<n> column=1 asc=1 desc=1 filter=1 export=1 tie=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_data_table.sh`, `scripts/smoke_data_table_filter.sh`, `scripts/smoke_data_table_sort.sh`) | Pending |
| Events calendar | Kind filter counts and statuses announce; sort and export are named; the location picker is Cancel-capable; pad, photo, and EN/DE are covered. | `EVENTS_KIND_FILTER status=ok checks=<n> counts=1 kinds=1 order=1 statuses=1 empty=1 nomatch=1 updates=1 focus=1 picker=1 keyboard=1 pad=1 photo=1 i18n=1 readonly=1`<br>`EVENTS_SORT status=ok checks=<n> time=1 kind=1 status=1 name=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1`<br>`EVENTS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 filter=1 status=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>`EVENT_LOCATION status=ok checks=<n> default=1 pick=1 cancel=1 focus=1 invalid=1 i18n=1`<br>(`scripts/smoke_events_kind_filter.sh`, `scripts/smoke_events_sort.sh`, `scripts/smoke_events_export.sh`, `scripts/smoke_events_panel.sh`) | Pending |
| Notifications centre | Unread badge exposes an a11y count; history rows have sort, filter, and search modes; Copy/Export bounded; anchored rows are true actions and non-actionable rows keep a reason; focus and pad covered. | `NOTIFICATION_UNREAD status=ok checks=<n> unread=1 badge=1 ack=1 clear=1 pad=1 i18n=1`<br>`NOTIFICATION_ACK status=ok checks=<n> persist=1 reload=1 isolate=1 corrupt=1 cap=1 readonly=1`<br>`NOTIFICATION_FILTER status=ok checks=<n> category=1 severity=1 empty=1 pad=1 focus=1 i18n=1`<br>`NOTIFICATION_SEARCH status=ok checks=<n> query=1 combine=1 empty=1 clear=1 keys=1 focus=1 i18n=1 readonly=1`<br>`NOTIFICATION_SORT status=ok checks=<n> time=1 oldest=1 severity=1 category=1 name=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1`<br>`NOTIFICATIONS_EXPORT status=ok checks=<n> copy=1 export=1 filter=1 search=1 empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1`<br>`NOTIFICATION_FOCUS status=ok checks=<n> target=1 missing=1 global=1 pad=1 readonly=1 i18n=1`<br>`NOTIFICATION_ACTIONS status=ok checks=<n> anchor=1 activate=1 disabled=1 stale=1 pad=1 reduced=1 readonly=1 i18n=1`<br>(`scripts/smoke_notification_*.sh`, `scripts/smoke_notifications_export.sh`) | Pending |

### 3.5 Editors, chat, and multiplayer surfaces

| Surface | Screen-reader semantics (names/descriptions/live regions) | Automated evidence (smoke script + exact marker) | Manual status |
|---|---|---|---|
| Blueprint editor | Title, palette chips, stats/history live text, metadata fields, save/load/library actions, room panel, and errors carry names and bounded descriptions; status errors assert. | `BLUEPRINT_EDITOR_A11Y status=ok checks=<n> labelled=<n>`<br>`EDITOR_HELP_FILTER status=ok checks=<n> filter=1 key=1 action=1 group=1 clear=1 nomatch=1 esc=1 pad=1 a11y=1 i18n=1 readonly=1`<br>(`scripts/smoke_editor.sh`, `scripts/smoke_editor_help_filter.sh`) | Pending |
| Blueprint browser and library | Root, filter, sort, list/selection with name+hash, details, copy/delete hints, and preview/no-preview state are named; dependency rows and gallery sort keep a11y bounds. | `BLUEPRINT_BROWSER status=ok checks=<n> rows=3 thumbs=1 missing=1 filter=1 keys=1 sort=1 copy=1 deps=1 gallery=1 depsort=1`<br>`BLUEPRINT_DEPS status=ok checks=<n> resolved=1 order=1 missing=1 cycle=1 idempotent=1 duplicate=1 cancel=1 pad=1 a11y=1 i18n=1 readonly=1`<br>`BLUEPRINT_EXPORT status=ok checks=<n> export=1 full=1 filter=1 sort=1 gallery=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`<br>`EDITOR_LIBRARY_COPY_HASH status=ok checks=<n> copy=1 hash=1 empty=1 focus=1 pad=1 i18n=1 readonly=1`<br>(`scripts/smoke_blueprint_browser.sh`, `scripts/smoke_blueprint_deps.sh`, `scripts/smoke_blueprint_export.sh`, `scripts/smoke_editor_library_copy_hash.sh`) | Pending |
| Voxel editor (placed-blueprint edits) | Every control has a name and a description bounded to 160 characters, regenerated from visible text; the revision/bounds readouts and bridge log are polite live regions while the status line is assertive. | `VOXEL_EDITOR_A11Y status=ok checks=<n>`<br>(`scripts/smoke_voxel_editor.sh`; [[79 - Voxel Edit Sync]]) | Pending |
| Chat panel | Transcript is a polite live region; status/error is assertive; title, draft, send, counter, unread badge, help, pad footer, and status are named/described; RTL and Copy are covered. | `CHAT_PANEL_A11Y status=ok checks=<n>`<br>`CHAT_PANEL_FOCUS status=ok checks=<n>`<br>`CHAT_PANEL_GAMEPAD status=ok checks=<n>`<br>`CHAT_COPY status=ok checks=<n> copy=1 full=1 ignore=1 empty=1 focus=1 pad=1 i18n=1 readonly=1`<br>`RTL_CHAT_PANEL status=ok checks=<n> rtl=1 en=1 pad=1 input=1 a11y=1 i18n=1`<br>(`scripts/smoke_chat_panel.sh`, `scripts/smoke_chat_copy.sh`, `scripts/smoke_rtl_chat_panel.sh`) | Pending |
| Server status panel | Every value row and the status line are named/described; tick/snapshot updates are polite while failures assert; Copy snapshot is named and pad reachable. | `SERVER_STATUS_PANEL_A11Y status=ok checks=<n>`<br>`SERVER_STATUS_COPY status=ok checks=<n> copy=1 full=1 empty=1 focus=1 pad=1 readonly=1`<br>(`scripts/smoke_server_status_panel.sh`, `scripts/smoke_server_status_copy.sh`) | Pending |
| 3D multiplayer world client and placement lock | Persistent HUD fields (connection/error, session, tick/population/balance, pause, viewport, counts, checksums, placement, chat unread) are named/described; pause is polite and a failed/disconnected status asserts. Lock badge/list are polite and lock errors assert. | `MP_WORLD_A11Y status=ok checks=<n>`<br>`MP_WORLD_PAUSE status=ok checks=<n> paused=<true\|false>`<br>`MP_PLACEMENT_LOCK_A11Y status=ok checks=<n>`<br>(`scripts/smoke_mp_world_client.sh`, `scripts/smoke_mp_placement_ui.sh`) | Pending |
| Content-mismatch screen | Read-only local failure mode keeps input reachable; Try again is no-write and Back/Esc/B exits; a11y snapshot is asserted. | `LOCAL_CONTENT_MISMATCH status=ok checks=<n> missing=1 mismatch=1 malformed=1 valid=1 a11y=1 input=1 checksum=<8 hex>`<br>(`scripts/smoke_local_content_mismatch.sh`) | Pending |
| Resource apply dialog | The dialog's a11y snapshot is pinned. | `RESOURCE_APPLY_A11Y status=ok checks=<n>`<br>(`scripts/smoke_resource_apply.sh`) | Pending |

## 4. Semantics conventions

- **Bounded text.** The default contract is ≤120-character names and ≤240-character descriptions after pseudo expansion (`godot/advisor_export_smoke.gd`, `godot/age_roadmap_export_smoke.gd`, `godot/blueprint_export_smoke.gd`). Smaller caps exist where pinned: the campaign panel clips names at 80 and descriptions at 160 (`godot/campaign_panel.gd`), the advisor panel uses 80/160 too (`godot/advisor_panel.gd`), and the voxel editor bounds descriptions to 160 (`docs/79 - Voxel Edit Sync.md`).
- **Live regions.** Polite is the default for status and list updates; assertive is reserved for errors and rejections. The toast region maps info/completion to polite and errors to assertive unless the player chooses **Assertive**; the time-vote error line, settlement-screen rejection status, chat status/error, and server-status failures assert. Continuously changing text stays silent: the HUD clock is `accessibility_live = off` (`godot/time_controls.gd`).
- **Focus.** Panels use closed rings (no focus escapes to the world behind a modal), destructive confirmations default to **Cancel**, and closing restores focus to the control that opened the surface. The settlement screen's focus contract spells this out as `modal=trap esc=detail`; the keybind import picker restores focus to **Import**; the policy preset delete restores to **Delete preset**.
- **Pad navigation.** `pad=1` in a contract, or a dedicated `*_GAMEPAD` marker, means the smoke walked the surface with deterministic gamepad actions. Keyboard and pad use the same focus model.
- **Reduced motion.** UI reveals have no tween under Reduced motion and land in their final state with focus already set (`REDUCED_MOTION_UI ... pause=1 dialog=1 campaign=1 instant=1 focus=1`; `QUIT_CONFIRM ... instant=1`; `MENU_SETTINGS ... instant=1`). Bus line delete/duplicate contracts carry `motion=1`.

## 5. Procedure

1. Launch and traverse each surface with **Tab/arrow keys only**. Confirm focus is always visible and announced.
2. Activate each action once with Enter/Space and listen for the result announcement.
3. Trigger one success and one failure per surface (for example save success, save failure, invalid metadata, blocked door, empty browser filter) and confirm polite vs assertive behavior.
4. Change a value, press Cancel, then reopen: the announced value must match the restored value.
5. Switch EN→DE and repeat the labels for one menu, one editor panel, and one error. Fallback to English is acceptable only for a genuinely missing key; a raw key is a defect.
6. At 150% UI scale, confirm no announcement is duplicated by an off-screen copy of the same control.
7. For each surface, note whether the spoken text matches the marker's semantics (name + value), whether the live region announced once, and whether focus returned where the contract says it should.

## 6. Recording

Use the bug template from [[100 - Manual Test Checklist]] and add:

```text
Screen reader / version:
OS / display server:
UI scale:
Surface + control:
Spoken text (verbatim):
Expected:
Focus sequence before the issue:
Was it announced twice / not at all / stale?
```

Attach the support bundle from [[103 - Troubleshooting and Support Bundles]] only if logs are relevant; screen-reader output is usually captured with a short recording.

## 7. Preflight commands

Run these before booking a recorded pass. Keep the full output as evidence. A failing smoke is a blocker, not a note.

```bash
export GODOT=/path/to/godot

# Core gate: format, clippy, workspace tests
./scripts/check.sh

# Standalone UI registry (current list from --names), then one deterministic shard
./scripts/run_standalone_ui_smokes.sh --names
./scripts/run_standalone_ui_smokes.sh 0 4

# Focused screen-reader preflight: the contracts cited in §3
for s in \
  smoke_main_menu smoke_time_controls smoke_toast_a11y smoke_rtl_world_hud \
  smoke_pause_menu smoke_quit_confirm smoke_save_as smoke_reduced_motion_ui \
  smoke_controls_overlay smoke_menu_settings smoke_keybind_import_picker \
  smoke_achievements smoke_dashboard_index smoke_advisor_actions \
  smoke_construction_queue smoke_service_staffing smoke_events_summary \
  smoke_time_vote_ui smoke_settlement_screen smoke_settlement_editor \
  smoke_policy_editor smoke_district_panel smoke_bus_line_export \
  smoke_photo_metadata_export smoke_slot_cards smoke_settings_export \
  smoke_settings_export_import smoke_campaign_panel smoke_mod_manager \
  smoke_loans_sort smoke_maintenance_sort smoke_season_sort \
  smoke_research_sort smoke_data_table_sort smoke_events_sort \
  smoke_notification_sort smoke_chat_panel smoke_server_status_panel; do
  printf '== %s\n' "$s"
  "./scripts/$s.sh" || printf 'FAILED %s\n' "$s"
done
```

The aggregate is sharded deterministically; `--json` gives one machine-readable object per run. The focused loop is a subset, not a replacement for the full registry.

## 8. Known gaps

- The headless contracts cannot prove platform speech, announcement timing, interruption, or politeness under load. That is exactly what this pass adds.
- No recorded human screen-reader pass exists yet; every row in §3 stays **Pending** until one is attached.
- The connected multiplayer settlement surface and full destructive dialogs have their own focused contracts (`SETTLEMENT_SCREEN_CONNECTED`, `SETTLEMENT_SCREEN_CONFIRM`), but the manual pass still needs to cover them with a real server and a real screen reader.
- Visual/layout checks at 150% UI scale are separate from speech; the RTL/layout marker (`RTL_WORLD_HUD`) covers mirroring and bounds, not spoken order.

## 9. Related

- [[102 - Settings and Accessibility]] — shipped settings and a11y contracts.
- [[57 - Dashboard and Advisor]] — dashboard sections and their read-only contracts.
- [[100 - Manual Test Checklist]] — bug template and routes.
- [[101 - Phase 8 Release Readiness]] — screen-reader row.
- [[103 - Troubleshooting and Support Bundles]] — logs.
- [[16 - Localization]] — EN/DE keys, pseudo-locale bounds, and RTL rules.
