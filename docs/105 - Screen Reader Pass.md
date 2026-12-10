---
title: Screen Reader Pass
project: Townsmith
status: active
updated: 2026-12-10
tags:
  - townsmith
  - accessibility
  - qa
---

# 105 — Screen Reader Pass

> [!summary]
> A manual procedure for checking real screen-reader output on the shipped M0 surfaces. The headless a11y contracts assert names, descriptions, live regions, focus order, and bounds; this pass checks what the platform actually speaks. It complements [[102 - Settings and Accessibility]], not replaces it.

## 1. Setup

- **Linux:** Orca 46+ with Speech Dispatcher (or a desktop screen reader of choice).
- **Windows:** NVDA 2025+ (primary) and Narrator as a second opinion.
- Start with `./run.sh` and the EN locale; repeat key screens in DE.
- Log the screen reader version, OS, display scaling, and whether UI scale is 100/125/150%.

Report a defect when: a control is silent, the name is a raw key (`base.ui...`), the description is stale after a value change, focus jumps outside the intended surface, a live region never announces, or two controls have identical indistinguishable names.

## 2. Surface checklist

| Surface | What to hear | Pass/Fail |
|---|---|---|
| Main menu | Menu name; New City / Blueprints / Blueprint Editor / Terrain Preview / Multiplayer / Settings / Quit with hints; Resume when a save exists | |
| Settings | Title, each row label + current value, Reset defaults, Save, Cancel; changing volume/mute/window/VSync/FPS/UI scale/camera/color mode updates the value | |
| Slot picker | Slot name, timestamp, readable/corrupt state, rename/delete/copy/load hints | |
| Campaign panel | Objective title, current step, progress `n/5`, hint line; completion/residents/founded toasts announce once | |
| Pause menu | Title, Resume/Save/Restart/Save to slot/Main Menu/Quit values, volume/mute, confirmation text; Esc/B behavior | |
| Controls help | Full row list; focus stays trapped; Esc returns | |
| Blueprint editor | Title, palette chips (number/name/description), stats/history live text, name/author/tags, Save/Load/Library/New/Delete, room panel; status errors assert | |
| Library browser | Root field, filter, sort, list/selection name+hash, details, copy/delete hints, preview/no-preview state | |
| District panel / settlement screens | Table rows, selection details, action names, disable reasons | |
| Chat panel | Unread count, message list, input label, send status | |

## 3. Procedure

1. Launch and traverse each surface with **Tab/arrow keys only**. Confirm focus is always visible and announced.
2. Activate each action once with Enter/Space and listen for the result announcement.
3. Trigger one success and one failure per surface (for example save success, save failure, invalid metadata, blocked door, empty browser filter) and confirm polite vs assertive behavior.
4. Change a value, press Cancel, then reopen: the announced value must match the restored value.
5. Switch EN→DE and repeat the labels for one menu, one editor panel, and one error. Fallback to English is acceptable only for a genuinely missing key; a raw key is a defect.
6. At 150% UI scale, confirm no announcement is duplicated by an off-screen copy of the same control.

## 4. Recording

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

## 5. Known contract coverage

Headless contracts already assert the semantic model on these surfaces (`BLUEPRINT_EDITOR_A11Y`, `MAIN_MENU_A11Y`, `CAMPAIGN_PANEL_A11Y`, `CONTROLS_HELP`, `BLUEPRINT_BROWSER`, settlement/district/chat panels). They cannot prove platform speech, timing, or live-region politeness under load. This pass is the missing evidence.

## 6. Related

- [[102 - Settings and Accessibility]] — shipped settings and a11y contracts.
- [[100 - Manual Test Checklist]] — bug template and routes.
- [[101 - Phase 8 Release Readiness]] — screen-reader row.
- [[103 - Troubleshooting and Support Bundles]] — logs.
