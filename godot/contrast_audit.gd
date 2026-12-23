extends RefCounted

## WCAG contrast audit for the shipped settings, HUD, pause, editor, and
## migrated dashboard widgets (docs/102 §4, docs/101 colorblind/contrast row,
## docs/13 §7.2).
##
## Pure static tables and math: no scene, node, display, or file dependency. The
## owning scripts read the same constants from here, so the audit cannot drift
## from the colours the widgets render. `AUDIT_ROWS` is the default (`off`)
## table; `audit_rows(mode)` resolves the two mode-dependent rows by asking the
## shared colour helpers.
##
## Thresholds are WCAG 2.1 AA: 4.5:1 for normal text and 3:1 for large text
## (18.66 px bold or 24 px regular). The helper takes an explicit `large` flag
## so each table row states its own size class.
##
## Relative luminance is the WCAG sRGB definition (linearised channels), which is
## deliberately stricter/different from `color_mode.gd`'s raw Rec. 709 helper.
## That older function orders semantic colours; this one answers "can a player
## read this text".

const ColorMode = preload("res://color_mode.gd")
## Design-system tokens for the migrated main-menu and pause rows (docs/13
## §7). Shared constants above still serve the controls overlay, HUD, and
## editor.
const Design = preload("res://ui_theme.gd")

## Normal text threshold.
const NORMAL_MIN := 4.5
## Large text threshold.
const LARGE_MIN := 3.0

## Main menu / Settings tones. `off` keeps the shipped look.
const TITLE_COLOR := Color(0.92, 0.95, 1.0)
const TEXT_COLOR := Color(0.86, 0.9, 0.95)
const MUTED_COLOR := Color(0.62, 0.68, 0.76)
const ACCENT_COLOR := Color(0.98, 0.78, 0.25)
const BACKGROUND_COLOR := Color(0.06, 0.08, 0.11)
## Footer was (0.45, 0.5, 0.58) and failed normal text at 4.12:1. The lighter
## tone keeps the same hue and hierarchy while clearing 4.5:1.
const FOOTER_COLOR := Color(0.55, 0.61, 0.69)
const PANEL_BG := Color(0.1, 0.12, 0.16)
const PANEL_BORDER := Color(0.24, 0.29, 0.37)
const BUTTON_NORMAL_BG := Color(0.13, 0.16, 0.21)
const BUTTON_HOVER_BG := Color(0.18, 0.23, 0.3)
const BUTTON_PRESSED_BG := Color(0.2, 0.26, 0.34)
const BUTTON_BORDER := Color(0.28, 0.34, 0.43)
## Godot's dark-theme control text, also used by the unstyled Settings
## OptionButtons and the pause-menu buttons.
const CONTROL_TEXT_COLOR := Color(0.875, 0.875, 0.875)

## Pause menu.
const PAUSE_PANEL_BG := Color(0.07, 0.09, 0.12)
const PAUSE_PANEL_BORDER := Color(0.98, 0.78, 0.25, 0.65)
const PAUSE_STATUS_COLOR := Color(0.75, 1.0, 0.75)
const PAUSE_SETTINGS_COLOR := Color(0.78, 0.83, 0.9)
const PAUSE_VALUE_COLOR := Color(0.72, 0.78, 0.86)
const PAUSE_CONFIRM_BG := Color(0.09, 0.07, 0.07)
const PAUSE_CONFIRM_BORDER := Color(0.95, 0.52, 0.42, 0.8)
const PAUSE_CONFIRM_TITLE_COLOR := Color(1.0, 0.9, 0.86)
const PAUSE_CONFIRM_BODY_COLOR := Color(0.84, 0.8, 0.78)

## In-world HUD text read by the weather forecast line. The audited HUD rows
## below use the design-system surface/text tokens the stats column renders.
const HUD_TEXT_COLOR := Color(0.92, 0.95, 1.0)

## Editor panels and palette accent. `editor_accent` matches the editor's own
## `_mode_color` rule: `off` keeps the shipped gold, other modes use the shared
## selection role.
const EDITOR_PANEL_BG := Color(0.04, 0.05, 0.07, 0.82)
const EDITOR_ACCENT_COLOR := Color(1.0, 0.88, 0.42)

## Default (`off`) audit table. Every entry is
## `{name, fg, bg, size_px, large}`. Rows whose foreground changes by mode also
## carry `fg_mode`; `audit_rows` resolves it before evaluation.
const AUDIT_ROWS := [
	{"name": "main_menu.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_DISPLAY, "large": true},
	{"name": "main_menu.subtitle", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "main_menu.button", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "main_menu.button_hover", "fg_token": "text", "bg_token": "surface_raised", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "main_menu.hint", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "main_menu.footer", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "main_menu.settings.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "main_menu.settings.body", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "main_menu.settings.row", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "main_menu.settings.option", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "main_menu.settings.value", "fg_mode": "menu_accent", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "main_menu.settings.status", "fg_mode": "menu_accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "pause.title", "fg": Design.TEXT, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_DISPLAY, "large": true},
	{"name": "pause.button", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "pause.settings.note", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "pause.status", "fg": Design.SUCCESS, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "pause.hint", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "pause.settings.label", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "pause.volume.value", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "pause.confirm.title", "fg": Design.TEXT, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "pause.confirm.body", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_BODY, "large": false},
	# HUD chrome under the CanvasLayer (docs/13 §7.2). Token-backed rows are
	# evaluated once per theme mode, so every theme variant (dark, light, high
	# contrast) is audited instead of inheriting dark literals.
	{"name": "hud.treasury", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.population", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.time", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.status", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.time.clock", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.time.paused_banner", "fg_token": "accent", "bg_tint": {"token": "accent", "alpha": 0.14}, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "hud.time.button", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "hud.time.button_pressed", "fg_token": "on_accent", "bg_token": "accent", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "hud.chip.info", "fg_token": "text", "bg_chip": "info", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.chip.success", "fg_token": "text", "bg_chip": "success", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.chip.warning", "fg_token": "text", "bg_chip": "accent", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.chip.action", "fg_token": "accent", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "hud.toast", "fg_token": "text", "bg_token": "surface_raised", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.save.info", "fg_token": "info", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "hud.save.success", "fg_token": "success", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "hud.save.danger", "fg_token": "danger", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "hud.modal.success", "fg_token": "success", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.modal.danger", "fg_token": "danger", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.bulldoze", "fg_token": "danger", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.road_width", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "hud.build_pad", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "editor.accent", "fg_mode": "editor_accent", "bg_token": "surface", "size_px": 13, "large": false},
	# Migrated dashboard surfaces (docs/13 §7.2). Each row represents one text
	# role the owning widget renders, paired with the surface it draws on:
	# `surface` for panel bodies, `surface_alt` for header strips / resting
	# chips, and `surface_raised` for hovered controls. Faint placeholder and
	# disabled copy is readable content too: it clears AA on every surface it is
	# used on (surface, surface_alt, bg). The popup hint tone is audited on its
	# raised panel because the popup panel draws at surface_raised.
	{"name": "minimap.title", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "minimap.hint", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_CAPTION, "large": false},
	{"name": "minimap.control", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_CAPTION, "large": false},
	{"name": "minimap.control_hover", "fg_token": "text", "bg_token": "surface_raised", "size_px": Design.TYPE_CAPTION, "large": false},
	{"name": "minimap.action", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_CAPTION, "large": false},
	{"name": "minimap.legend.entry", "fg_token": "text", "bg_token": "surface_alt", "size_px": 8, "large": false},
	{"name": "minimap.legend.status", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": 8, "large": false},
	{"name": "campaign.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "campaign.progress", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "campaign.hint", "fg_token": "info", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "campaign.step_current", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "campaign.step_done", "fg_token": "success", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "demand.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "demand.row", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "demand.detail", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "events.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "events.summary", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "events.location", "fg": Design.ACCENT, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "events.empty", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "events.status_ok", "fg": Design.SUCCESS, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "events.status_error", "fg": Design.DANGER, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "events.pick_prompt", "fg": Design.ACCENT, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "budget.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "budget.header", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "budget.income", "fg": Design.SUCCESS, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "budget.expense", "fg": Design.DANGER, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "happiness.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "happiness.counts", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "happiness.good", "fg": Design.SUCCESS, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "happiness.warn", "fg": Design.ACCENT, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "happiness.bad", "fg": Design.DANGER, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "district_budget.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "district_budget.scope", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "district_budget.reason", "fg": Design.ACCENT, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "district_budget.income", "fg": Design.SUCCESS, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "district_budget.expense", "fg": Design.DANGER, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "events_summary.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "events_summary.detail", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "events_summary.status", "fg": Design.SUCCESS, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "construction_queue.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "construction_queue.phases", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "construction_queue.reason", "fg": Design.ACCENT, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "construction_queue.status", "fg": Design.SUCCESS, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "build_catalog.title", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "build_catalog.subtitle", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "build_catalog.entry", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "build_catalog.entry_selected", "fg_token": "accent", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "build_catalog.status_ok", "fg_token": "success", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "build_catalog.status_error", "fg_token": "danger", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "data_table.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "data_table.subtitle", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "data_table.header", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "data_table.cell", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "data_table.sort_selected", "fg": Design.ACCENT, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "blueprint_browser.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_DISPLAY, "large": true},
	{"name": "blueprint_browser.subtitle", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "blueprint_browser.ok", "fg": Design.SUCCESS, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "blueprint_browser.error", "fg": Design.DANGER, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "achievements.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "achievements.subtitle", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "achievements.status", "fg": Design.ACCENT, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "achievements.filter", "fg": Design.TEXT, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "achievements.filter_selected", "fg": Design.ACCENT, "bg": Design.SURFACE_ALT, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "achievements.group_earned", "fg": Design.ACCENT, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "achievements.claimed", "fg": Design.SUCCESS, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "age_roadmap.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "age_roadmap.detail", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_CAPTION, "large": false},
	{"name": "age_roadmap.current", "fg": Design.ACCENT, "bg": Design.SURFACE, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "age_roadmap.next", "fg": Design.INFO, "bg": Design.SURFACE, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "age_roadmap.reached", "fg": Design.SUCCESS, "bg": Design.SURFACE, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "age_roadmap.locked", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "controls.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "controls.hint", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "controls.heading", "fg": Design.ACCENT, "bg": Design.SURFACE, "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "controls.action", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "controls.key", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "controls.filter_status", "fg": Design.ACCENT, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "mod_manager.title", "fg": Design.TEXT, "bg": Design.SURFACE, "size_px": Design.TYPE_DISPLAY, "large": true},
	{"name": "mod_manager.subtitle", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "mod_manager.ok", "fg": Design.SUCCESS, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "mod_manager.error", "fg": Design.DANGER, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "mod_manager.muted", "fg": Design.TEXT_MUTED, "bg": Design.SURFACE, "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "district.title", "fg_token": "text", "bg_token": "bg", "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "district.line", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "district.muted", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "district.note", "fg_token": "text_muted", "bg_token": "bg", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "placement.title", "fg_token": "text", "bg_token": "surface_raised", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "placement.label", "fg_token": "text_muted", "bg_token": "surface_raised", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "placement.value", "fg_token": "text", "bg_token": "surface_raised", "size_px": Design.TYPE_SMALL, "large": false},
	# Save-slot picker (`main_menu.gd` `_build_slots_overlay` / `_refresh_slot_rows`
	# / `_render_slot_row_style`, docs/86, docs/97). The modal panel is `surface`;
	# each row paints its own state fill over it, and the footer/rename/delete
	# actions use the shared button presets.
	{"name": "save_slots.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "save_slots.hint", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.section_label", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "save_slots.search.placeholder", "fg_token": "text_faint", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.sort.option", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.no_match", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.status", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.row.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.row.meta", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "save_slots.row.hover", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.row.selected", "fg_token": "text", "bg_tint": {"token": "accent", "alpha": 0.18}, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.row.corrupt", "fg_token": "danger", "bg_tint": {"token": "danger", "alpha": 0.1}, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.row.unreadable", "fg_token": "text_muted", "bg_tint": {"token": "surface_alt", "alpha": 0.6}, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.row.empty", "fg_token": "text_faint", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.action.secondary", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.action.ghost", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.action.primary", "fg_token": "on_accent", "bg_token": "accent", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.action.danger", "fg_token": "danger", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "save_slots.action.danger_hover", "fg_token": "on_accent", "bg_token": "danger", "size_px": Design.TYPE_BODY, "large": false},
	# Advisor (advisor_panel.gd): action rows sit on the HUD stats card.
	{"name": "advisor.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "advisor.detail", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_CAPTION, "large": false},
	{"name": "advisor.severity_critical", "fg_token": "danger", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "advisor.severity_warning", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "advisor.severity_info", "fg_token": "info", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	# Performance HUD (perf_hud.gd): sample tones on the stats card.
	{"name": "perf_hud.label", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "perf_hud.good", "fg_token": "success", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "perf_hud.warn", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "perf_hud.bad", "fg_token": "danger", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	# Bus lines overview and line editor (bus_lines.gd, bus_line_editor.gd).
	{"name": "bus_lines.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "bus_lines.subtitle", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "bus_lines.summary", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "bus_lines.empty", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "bus_lines.overflow", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_CAPTION, "large": false},
	{"name": "bus_lines.status", "fg_token": "success", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "bus_line_editor.title", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "bus_line_editor.subtitle", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "bus_line_editor.selected", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "bus_line_editor.empty", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "bus_line_editor.overflow", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "bus_line_editor.confirm", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "bus_line_editor.status", "fg_token": "danger", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "bus_line_editor.duplicate", "fg_token": "success", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	# Chat panel (chat_panel.gd).
	{"name": "chat.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "chat.ignore", "fg_token": "info", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "chat.transcript", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "chat.status", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "chat.counter", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "chat.placeholder", "fg_token": "text_faint", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "chat.badge", "fg_token": "accent", "bg_tint": {"token": "accent", "alpha": 0.16}, "size_px": Design.TYPE_SMALL, "large": false},
	# Citizen detail (citizen_detail.gd).
	{"name": "citizen_detail.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "citizen_detail.heading", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "citizen_detail.label", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "citizen_detail.value", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "citizen_detail.reason", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "citizen_detail.hint", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "citizen_detail.action", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	# Building detail (building_detail.gd).
	{"name": "building_detail.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "building_detail.heading", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "building_detail.phase", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "building_detail.label", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "building_detail.value", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "building_detail.reason", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "building_detail.repair", "fg_token": "success", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "building_detail.hint", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "building_detail.status", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "building_detail.row", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	# District policy editor (district_policy_panel.gd).
	{"name": "district_policy.title", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "district_policy.subtitle", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "district_policy.bounds", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "district_policy.empty", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "district_policy.projection", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "district_policy.status", "fg_token": "success", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "district_policy.hint", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	# Keybind profile import picker (keybind_profiles.gd).
	{"name": "keybind_profiles.entry", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "keybind_profiles.entry_invalid", "fg_token": "danger", "bg_tint": {"token": "danger", "alpha": 0.1}, "size_px": Design.TYPE_BODY, "large": false},
	{"name": "keybind_profiles.code_ok", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "keybind_profiles.code_error", "fg_token": "danger", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "keybind_profiles.conflict_clean", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "keybind_profiles.conflict", "fg_token": "danger", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	# First-hour guide (first_hour_guide.gd).
	{"name": "first_hour.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "first_hour.progress", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "first_hour.advice", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_CAPTION, "large": false},
	{"name": "first_hour.step_done", "fg_token": "success", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "first_hour.step_active", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "first_hour.step_pending", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "first_hour.hint_active", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_CAPTION, "large": false},
	{"name": "first_hour.hint_pending", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_CAPTION, "large": false},
	{"name": "first_hour.link", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "first_hour.link_muted", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	# Loans panel (loans_panel.gd).
	{"name": "loans.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "loans.reason", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "loans.unavailable", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "loans.confirm", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "loans.amount", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "loans.placeholder", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "loans.error", "fg_token": "danger", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "loans.status", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "loans.row", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "loans.action", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	# Locate panel (locate_panel.gd): modal surface.
	{"name": "locate.title", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "locate.subtitle", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "locate.search_label", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "locate.search_text", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "locate.search_placeholder", "fg_token": "text_faint", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "locate.filter_status", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "locate.empty", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "locate.status", "fg_token": "accent", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "locate.hint", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "locate.row_label", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "locate.row", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	# Maintenance panel (maintenance_panel.gd).
	{"name": "maintenance.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "maintenance.reason", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "maintenance.confirm", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "maintenance.status", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "maintenance.row_detail", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "maintenance.row", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	# Land value panel (land_value_panel.gd): modal surface.
	{"name": "land_value.title", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "land_value.summary", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "land_value.sort_label", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "land_value.empty", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "land_value.status", "fg_token": "success", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "land_value.hint", "fg_token": "text_muted", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "land_value.row", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "land_value.row_hover", "fg_token": "text", "bg_token": "surface_raised", "size_px": Design.TYPE_BODY, "large": false},
	# Content mismatch screen (content_mismatch_screen.gd).
	{"name": "content_mismatch.title", "fg_token": "danger", "bg_token": "surface", "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "content_mismatch.code", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "content_mismatch.message", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "content_mismatch.hash", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "content_mismatch.instruction", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "content_mismatch.safety", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "content_mismatch.button", "fg_token": "text", "bg_token": "surface_alt", "size_px": Design.TYPE_BODY, "large": false},
	# Editor help and first-run guide (editor_help.gd, editor_onboarding.gd).
	{"name": "editor_help.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "editor_help.empty", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "editor_help.hint", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "editor_help.filter_label", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "editor_help.filter_text", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "editor_help.filter_placeholder", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "editor_help.filter_status", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "editor_help.heading", "fg_token": "accent", "bg_token": "surface", "size_px": Design.TYPE_TITLE, "large": false},
	{"name": "editor_help.keys", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "editor_help.action", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "editor_onboarding.title", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_HEADING, "large": true},
	{"name": "editor_onboarding.intro", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "editor_onboarding.keys", "fg_token": "text_muted", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "editor_onboarding.action", "fg_token": "text", "bg_token": "surface", "size_px": Design.TYPE_BODY, "large": false},
	{"name": "text_faint.surface", "fg_token": "text_faint", "bg_token": "surface", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "text_faint.surface_alt", "fg_token": "text_faint", "bg_token": "surface_alt", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "text_faint.bg", "fg_token": "text_faint", "bg_token": "bg", "size_px": Design.TYPE_SMALL, "large": false},
	{"name": "popup.accelerator", "fg_token": "text_muted", "bg_token": "surface_raised", "size_px": Design.TYPE_BODY, "large": false},
]


## WCAG linearisation of one sRGB channel in 0..1.
static func linear_channel(channel: float) -> float:
	var c := clampf(channel, 0.0, 1.0)
	if c <= 0.03928:
		return c / 12.92
	return pow((c + 0.055) / 1.055, 2.4)


## WCAG relative luminance. Alpha is ignored: every audited pair is evaluated on
## its opaque tone (callers pass a nearly opaque panel for translucent chrome).
static func relative_luminance(color: Color) -> float:
	return (
		0.2126 * linear_channel(color.r)
		+ 0.7152 * linear_channel(color.g)
		+ 0.0722 * linear_channel(color.b)
	)


## Contrast ratio in 1.0..21.0. Order-independent.
static func ratio(fg: Color, bg: Color) -> float:
	var first := relative_luminance(fg)
	var second := relative_luminance(bg)
	var lighter := maxf(first, second)
	var darker := minf(first, second)
	return (lighter + 0.05) / (darker + 0.05)


## True when a ratio clears the WCAG AA threshold for its text class.
static func passes(value: float, large: bool) -> bool:
	return value >= (LARGE_MIN if large else NORMAL_MIN)


## Settings value/status accent for a colour mode and theme mode. `off` keeps
## the shipped gold on the dark dashboard and uses the light/high-contrast
## accent token on the accessibility variants; the other colour modes reuse the
## shared accent role so the menu follows the editor and HUD palette.
## `theme_mode` defaults to the active mode.
static func menu_accent(mode, theme_mode = null) -> Color:
	var theme_id := Design.mode() if theme_mode == null else Design.sanitize_mode(theme_mode)
	var light := theme_id == Design.MODE_LIGHT
	if ColorMode.sanitize(mode) != "off":
		var accent := ColorMode.semantic(mode, "accent")
		# The CVD accents are tuned for the dark dashboard; on the light
		# accessibility variant keep the hue but step the tone down until small
		# accent text clears AA on the paper surface.
		return _readable_on(accent, Design.LIGHT_SURFACE) if light else accent
	if light:
		return Design.LIGHT_ACCENT
	if theme_id == Design.MODE_HIGH_CONTRAST:
		return Design.HC_ACCENT
	return ACCENT_COLOR


## Deterministic contrast floor for a small-text accent: darken in 5% steps
## until it clears WCAG AA on `background` (at most to black).
static func _readable_on(accent: Color, background: Color) -> Color:
	var value := accent
	for _step in 20:
		if ratio(value, background) >= NORMAL_MIN:
			break
		value = value.darkened(0.05)
	return value


## Editor palette accent for a colour mode, mirroring `editor.gd`'s rule.
## `theme_mode` defaults to the active theme; the Light and High contrast
## variants use their own accent so small accent text stays readable on the
## paper/black surfaces.
static func editor_accent(mode, theme_mode = null) -> Color:
	var theme_id := Design.mode() if theme_mode == null else Design.sanitize_mode(theme_mode)
	if ColorMode.sanitize(mode) == "off":
		if theme_id == Design.MODE_LIGHT:
			return Design.LIGHT_ACCENT
		if theme_id == Design.MODE_HIGH_CONTRAST:
			return Design.HC_ACCENT
		return EDITOR_ACCENT_COLOR
	var accent := ColorMode.semantic(mode, "selection")
	if theme_id == Design.MODE_LIGHT:
		return _readable_on(accent, Design.LIGHT_SURFACE)
	return accent


## Resolve `AUDIT_ROWS` for one colour mode and theme mode. Entries keep the
## documented `{name, fg, bg, size_px, large}` shape; `fg_mode` and the
## `*_token` / `bg_chip` / `bg_tint` sources are consumed here. Theme-token rows
## are evaluated against the selected palette, so the same table audits the
## dark dashboard, the light accessibility variant, and the high-contrast
## variant.
static func audit_rows(
	mode := ColorMode.DEFAULT_MODE, theme_mode := Design.MODE_DARK
) -> Array:
	var tokens := Design.palette_for(theme_mode)
	var rows: Array = []
	for row in AUDIT_ROWS:
		var entry: Dictionary = row.duplicate()
		if entry.has("fg_token"):
			entry["fg"] = tokens[str(entry["fg_token"])]
		if entry.has("bg_token"):
			entry["bg"] = tokens[str(entry["bg_token"])]
		if entry.has("bg_chip"):
			entry["bg"] = chip_surface(tokens, str(entry["bg_chip"]))
		if entry.has("bg_tint"):
			var tint: Dictionary = entry["bg_tint"]
			entry["bg"] = tokens[str(tint.get("base", "surface"))].lerp(
				tokens[str(tint.get("token", "accent"))], float(tint.get("alpha", 0.14))
			)
		var source := str(entry.get("fg_mode", ""))
		if source == "menu_accent":
			entry["fg"] = menu_accent(mode, theme_mode)
		elif source == "editor_accent":
			entry["fg"] = editor_accent(mode, theme_mode)
		for key in ["fg_mode", "fg_token", "bg_token", "bg_chip", "bg_tint"]:
			entry.erase(key)
		rows.append(entry)
	return rows


## Passive HUD chip fill: the card surface tinted by the semantic tone, kept in
## step with `world_placement.gd`'s `_hud_chip_style`.
static func chip_surface(tokens: Dictionary, tone: String) -> Color:
	return tokens["surface"].lerp(tokens.get(tone, tokens["accent"]), 0.12)
