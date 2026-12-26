---
title: Localization
project: Townsmith
status: active
updated: 2026-12-26
tags:
  - townsmith
  - localization
  - i18n
  - modding
---

# 16 — Localization

> [!decision] D-022 — English + German at launch, moddable language packs
> Every user-facing string is externalized from the first implementation. English is the source language; German ships at launch. Additional languages are added through language packs, including community/mod packs later.

> [!info] Coverage audit
> [[69 - Localization Audit]] inventories the remaining hard-coded strings (HUD, dashboard shell and body, tutorial, content names, advisor, errors), separates player-facing from developer-only text, proposes key names and interpolation rules, and defines the phased migration and smoke/CI gate. It reflects the inline 111-key editor table and 708-key `godot/world_i18n.gd` table at the time of that audit (current totals: see [[96 - M0 String Audit]] §10); there is no `godot/locale/` at this commit. HUD shell/status/body, dashboard shell/body (including the settlement selector and compact policy editor), role-player modals, advisor titles/details, content names, and EN/DE number formatting are keyed; developer-only debug text remains English; content names resolve through the content table. The static gate (`scripts/check_locale.sh`) parses all three tables with independent floors pinned to the current table sizes (editor 399, world 7,982, content 34) and reports a missing-EN/missing-DE count per table (current output: `LOCALE_CHECK editor=399 world=7982 content=34 missing_de=0 status=ok`). The standalone developer chat panel uses the `base.ui.chat.*` keys, and the standalone settlement editor uses the `base.ui.settlement_editor.*` keys for its title, form/report labels, action/status/error lines, and empty/help text. The dashboard settlement tax control uses `base.ui.dashboard.settlement_tax.*`. The chat panel exposes `set_locale()` as a test hook that resolves `de_DE` to `de`, resolves loaded pack codes and their `direction` field, falls back to English for unsupported locales, refreshes labels/direction, and never touches entries or `last_seq`. Player names and message bodies stay raw. A separate data-only `godot/content_i18n.gd` table holds 34 EN / 34 DE display-name keys for starters, utilities, industries, services, and tutorial steps. The static gate parses it with a 34-key floor and the same parity/placeholder checks; the HUD, citizen panel, starter/industry/service modals, and 3D labels resolve through it; the scene smoke checks `content_ui=ok`. `WorldI18n.format_int`/`format_float` provide EN/DE grouping and decimal separators; HUD and dashboard quantities now use them, while ids, coordinates, seeds, advisor detail parameters, the citizen panel, and the loan modal stay raw. Smoke checks `number_i18n=ok` including a dashboard grouped value. The content schema gate validates **4 schema files / 41 entries** (`CONTENT_SCHEMA files=4 entries=41 status=ok`). There is no `godot/locale/` at this commit.

> [!info] German completeness pass (2026-12-12)
> At that pass, all **3,413 gated runtime keys** (then 335 editor + 3,044 world + 34 content) plus the blueprint browser's inline EN/DE table carried a reviewed German value; that snapshot printed `LOCALE_CHECK editor=335 world=3044 content=34 missing_de=0 status=ok`. The tables have grown since: the current gate prints `LOCALE_CHECK editor=399 world=7982 content=34 missing_de=0 status=ok` and the per-file floors are pinned to 399 / 7,982 / 34, so removing a key without updating the table fails the gate. The pass removed formal `Sie`, English leftovers (`Blueprint`, `Crew`, `Master-Lautstärke`, `Banner`, `LMB/RMB`), and split terminology (Blaupause/Bauplan, Wohnraum/Wohnungen, Stellen/Arbeitsplätze). It covers the first-settlement guide, camera presets, demand panel, notification centre and categories, toast announcements, time controls, bulldoze, road runs, save thumbnails, settings, keybind conflicts, and pack fonts.
>
> **Scope:** the standalone mod manager chrome remains developer-only English (GD-03); its player-facing live-pack selection section (`base.ui.mod_live_pack.*`) and selection export (`base.ui.mod_selection.export.*`) carry reviewed EN/DE keys. Photo mode, the bug-report bundle, and pack hot reload have since landed with their EN/DE keys included in the current totals. Player names, chat bodies, ids, and protocol codes stay raw.

## 1. Goals

- Ship **English and German** at launch.
- Never hard-code user-facing text in GDScript, Rust, scenes, or content data.
- Let each player choose their language independently, including in multiplayer.
- Make language packs **data**, not code, so mods and community translators can add languages without rebuilding the game.
- Keep the door open for more languages, right-to-left scripts, and voiceover later.

### German glossary (2026-12-12)

One German term per concept across menu, HUD, editor, and docs. Use informal **du**, sentence case, and imperative buttons. Hyphenate compounds only where the established table already does (`Bauplan-Editor`, `Bauplan-Name`, `Bauplan-Netz`) and keep the closed compound elsewhere (`Bauplanbibliothek`).

| Concept | German | Notes |
|---|---|---|
| blueprint | **Bauplan** (pl. Baupläne) | `.tsbp` package is a **Bauplanpaket**; never `Blueprint` or `Blaupause` |
| district | **Stadtteil** | not `Bezirk` or `Distrikt` |
| settlement | **Siedlung** | city is **Stadt**; the tutorial founds a Siedlung |
| treasury | **Staatskasse** | descriptive balance lines may say **Saldo** |
| bulldoze | **Abriss** | verb **abreißen**; never `Bulldoze` in player text |
| autosave | **Automatisch speichern** | row label and a11y text use the same phrase |
| residents | **Bewohner** | population is **Bevölkerung**; citizens as a panel are **Bürger** |
| housing | **Wohnungen** | counts read `{n} Wohnungen`, not `Wohnraum` |
| jobs | **Arbeitsplätze** | `Stellen` is only for a physical site count, now **Anlagen** |
| construction crew | **Bautrupp** | not `Crew` |
| civic service | **Bürgerdienst** (pl. Bürgerdienste) | the dashboard section and action messages agree |
| utility | **Versorgung**; site **Anlage** | water and power are `Wasser` and `Strom` |
| lot | **Grundstück** | zone is **Grundstückszone** |
| road run | **Straßenlauf** | drag-run mode and its undo toast |
| demand / needs | **Nachfrage** / **Bedarf** | the F1 panel is `Nachfrage & Kapazität` |
| notification | **Benachrichtigung** | transient banner is **Einblendung**; the list is **Verlauf** |
| camera preset / view | **Kameravoreinstellung** / **Kameraansicht** | presets are rebound; views 1–4 are stored per save |
| keybind conflict | **Tastenkonflikt** | row action is `{action} zurücksetzen` |
| save slot / save file | **Slot** / **Spielstand** | a Slot holds a Spielstand; picker rows say Spielstand |

### Production settlement surface

The production settlement shell (`godot/settlement_screen.gd`) owns `base.ui.settlement_screen.*` in `world_i18n.gd` (67 keys, EN/DE): list/detail labels, member roles/permissions, tax projection, action names, localized disable reasons, rename validation, and destructive confirmations. Named placeholders are `{name}`, `{id}`, `{revision}`, `{code}`, `{person}`, and `{tax}`; numbers go through `WorldI18n.format_int`/`format_float`.

Server and bridge rejection codes stay raw (`settlement.*`, `player.*`, `content.*`). The UI may show the code verbatim and pair it with a localized reason; it must not translate the code itself. Player names, settlement names, and chat bodies are data and stay raw. The standalone server-status panel and multiplayer probes are developer-only English and are not part of the launch string budget.

## 2. Non-goals for v1

- Full voiceover in every language.
- Full right-to-left UI at launch. The direction resolver, pseudo-RTL gate, main-menu/world-HUD/blueprint-editor-shell, connected settlement screen, standalone settlement/policy editors, and standalone chat panel mirroring, and smokes are groundwork only (see §11c); RTL translations, reviewed Arabic/Hebrew glyph coverage, in-game chat wiring, and a recorded RTL visual pass remain later work. Per-pack fonts are supported (§11d).
- Machine-translated launch text. German should be reviewed by a fluent speaker.
- Translating server logs, console commands, IDs, or player chat.

## 3. Supported languages

| Language | Code | Launch | Notes |
|---|---|---|---|
| English | `en` | ✅ | Source language and fallback |
| German | `de` | ✅ | Reviewed translation; umlauts and ß must render correctly |
| Community/mod | any | Later | Language packs, namespaced keys, fallback to English |

- The player can select a language in Settings; the default follows the OS locale when supported, otherwise English.
- Language changes apply immediately where possible; no restart for UI strings.
- Content mods can ship their own translations; missing keys fall back to English, then to the key itself.

## 4. What is localized

- UI: menus, buttons, tooltips, settings, build tools, overlays, alerts.
- Content: building names, room names, prop names, material names, job titles, needs, policies, ages, technologies.
- Tutorials, advisor lines, notifications, newspapers, event text.
- Errors shown to players (not internal logs).
- Benchmark UI and result explanations.
- Subtitles for any voiced lines (voiceover itself is later).

## 5. What is not localized

- Internal IDs, save keys, database columns, content IDs, mod IDs.
- Console commands and admin logs.
- Player chat and player-authored names.
- Code, comments, and developer documentation.
- Network protocol fields.

## 6. Architecture

### Key-based strings

Every string has a stable key:

```text
base.ui.build_menu.title
base.building.house.small.name
base.building.house.small.description
base.job.lumberjack.name
mod.copper_age.item.copper_ore.name
```

- `base.` is the base-game namespace.
- Mods use their own namespace, e.g. `mod.<mod_id>.`.
- Keys never change when text changes; changing a key is a content migration.
- Parameters use named placeholders: `{count}`, `{name}`, `{amount}`. Never concatenate translated fragments.

### Runtime lookup

```text
player locale
  → base language (e.g. de)
  → English (en)
  → key itself (visible fallback for missing translations)
```

- The client owns the player's locale.
- The server sends **keys + parameters**, never pre-localized strings.
- Each client resolves the key locally, so two players can see different languages in the same session.
- The server logs keys/English, not the client's language.

### Source format

- Base game: spreadsheet-friendly CSV or JSON with `key`, `en`, `de`, and `context` columns/fields.
- Build step validates keys, duplicates, missing translations, and placeholder mismatches.
- The build compiles the table into the runtime format used by both Godot and the Rust core.
- Mod language packs: JSON files under `lang/<code>.json` in the mod package.

Example CSV:

```csv
key,en,de,context
base.ui.build_menu.title,Build, Bauen,Main build menu title
base.building.house.small.name,Small House,Kleines Haus,Building name
base.notification.low_water,Water pressure is low in {district}.,Der Wasserdruck in {district} ist niedrig.,Notification
```

Example mod language pack:

```json
{
  "locale": "de",
  "namespace": "mod.copper_age",
  "version": 1,
  "strings": {
    "item.copper_ore.name": "Kupfererz",
    "item.copper_ore.description": "Ein weiches Metall für Werkzeuge und Leitungen."
  }
}
```

## 7. Content localization

Content data references keys, not display names:

```json
{
  "id": "base:building/house_small",
  "name_key": "base.building.house.small.name",
  "description_key": "base.building.house.small.description"
}
```

- The UI resolves the key at display time.
- Search and filtering use the localized name, plus the stable ID as a fallback.
- Blueprint metadata stores keys; player-authored names are stored as text and are not translated.
- Mod content must provide English keys at minimum; other languages are optional with fallback.

## 8. Numbers, dates, units, and plurals

- Use locale-aware formatting for numbers, decimals, dates, and times.
- German uses `1.234,56`; English uses `1,234.56`.
- `WorldI18n.format_int`/`format_float` follow the locale and pack
  `number_format` (§11f); `format_date`/`format_time`/`format_datetime` follow
  the validated pack `formats` patterns (§11g).
- SI units stay the same (liters, m³, meters), but unit labels and spacing follow the locale.
- Use plural rules for counts: `{count} citizen` / `{count} citizens`; German `{count} Einwohner` (invariant) and other nouns with correct plural forms.
- Prefer full sentences with placeholders over concatenated fragments.
- Keep translated text ~30% longer than English in UI layouts; German compounds can be long.

## 9. Fonts and UI

- Fonts must cover German: `ä ö ü ß Ä Ö Ü`, quotes, dashes, and the euro sign.
- Use a font fallback chain; do not ship a font that silently drops glyphs.
- Test UI at 100%, 125%, 150%, and 200% text scale.
- Avoid fixed-width buttons for labels; use wrapping and flexible layouts.
- Right-to-left support is a later architecture concern; keep text flow direction abstracted. The 2026-12-12 groundwork adds `LanguagePacks.direction()`, a pseudo-RTL generator, and main-menu `layout_direction` mirroring (§11c); the 2026-12-28 follow-up adds world HUD/dashboard, world-modal, pause-overlay, and overlay-legend mirroring with `WorldI18n.locale_changed` refresh and EN restore; the 2026-12-29 follow-up mirrors the blueprint editor 2D shell, library popup, modal overlays, dialog windows, and the standalone chat panel with LTR-readable draft/badge/transcript fields; the 2026-12-18 follow-up mirrors the standalone settlement and district policy editors through `UiDirection` with LTR numeric/value fields; the 2026-12-30 follow-up mirrors the connected-capable settlement screen (`settlement_screen.gd`) with LTR rename/bridge values. Per-pack fonts are supported (§11d), while full RTL translation, reviewed Arabic/Hebrew glyph coverage, in-game chat wiring, and a recorded RTL visual pass remain open.

## 10. Multiplayer

- Server messages, errors, and notifications are **keys + parameters**.
- Each client localizes with its own locale.
- Example: server sends `base.error.not_enough_money { "cost": 500 }`; the German client sees the German string.
- Server logs remain English for admin readability.
- Player chat is raw text and is never auto-translated.
- Language packs are client-side; the server does not need to install them unless a mod's content requires the same language keys. Content mods still need their base English keys on the server for validation.

## 11. Modding

- A mod can add a language pack without adding gameplay code.
- Language packs are namespaced and versioned.
- A mod can add keys, but cannot silently override base-game keys. Overrides require an explicit `override: true` and are listed in the mod manifest.
- Missing keys fall back to English; the UI can show a subtle “missing translation” marker in developer mode.
- Server manifests record language-pack hashes so clients can detect mismatches for modded content.
- Developer-only scenes (the voxel editor and the read-only mod manager) stay English-only until they become player-facing. Keys are not added ahead of a consuming surface; the 2026-12-04 mod-manager localization attempt was reverted for that reason. This is a recorded audit exemption (GD-03, 2026-12 audit); non-English locales intentionally fall back to the English labels in these developer scenes.

## 11b. Community language packs (2026-12-10)

D-022 promised moddable language packs; v1 ships the data-only loader.

**Path:** `user://languages/<code>.json` (max 16 packs, 5000 keys, 512 KiB per
file). `en` and `de` are reserved and always win.

```json
{
  "code": "fr",
  "name": "Français",
  "version": 1,
  "font": "res://fonts/PackSans-Regular.ttf",
  "fallbacks": ["res://fonts/PackSans-Symbols.ttf"],
  "keys": {
    "base.ui.menu.title": "Villeforge"
  }
}
```

- `code` must match `^[a-z]{2,3}(_[A-Z]{2})?$`; `name` is optional (defaults to
  the code) and bounded to 64 visible characters; `version` is advisory.
- Values are single strings, at most 200 characters, with no control characters
  (tab and newline allowed). Unknown top-level fields are ignored so a newer
  pack stays loadable.
- A malformed pack is skipped with a reason code (`invalid_json`,
  `invalid_code`, `invalid_keys`, `invalid_value`, `duplicate_code`,
  `too_many_packs`, `unreadable`) and never blocks the game.
- Discovered packs appear after EN/DE in the Settings **Language** row. A key a
  pack omits falls back to the built-in English string, so a partial pack is
  safe. The chosen code persists in `[ui] language`.
- Packs are discovered on the first `WorldI18n.new()` of a process, so a pack
  already in `user://languages/` at launch is active on the first frame without
  a directory change. Discovery is guarded once per process; scene changes
  reuse the table, explicit reloads replace it (never append), and removing a
  file restores the English fallback.
- Pack codes resolve case-insensitively while preserving the advertised casing (`available_locales()` keeps e.g. `pt_BR`; `set_locale("pt_BR")` and `set_locale("pt_br")` both select it, with language-prefix fallback).
- Packs are data only: no scripts. Layout direction is one optional
  `direction` field (`ltr` / `rtl`, §11c); per-pack fonts are optional
  `font` / `fonts` / `fallbacks` fields (§11d); number separators and grouping
  come from an optional `number_format` object (§11f); date/clock token
  patterns and the shared formatter come from an optional `formats` object
  (§11g). RTL translations remain open.
- `LANGUAGE_PACK status=ok checks=14 packs=1 fallback=1`
  (`scripts/smoke_language_pack.sh`) covers discovery, apply, a missing-key
  fallback, a malformed skip, the UI row, Cancel, and persistence.
  `PACK_DISCOVERY status=ok startup=1 idempotent=1 fallback=1 removed=1`
  (`scripts/smoke_pack_discovery.sh`) installs a pack into an isolated
  `XDG_DATA_HOME` before boot and covers first-frame load, repeated-reload
  idempotence, and removal.

## 11c. Right-to-left groundwork (2026-12-12)

This slice makes direction a first-class, testable concern without claiming a
full RTL launch.

**Resolver.** `LanguagePacks.direction(locale, packs = [])` returns `ltr` or
`rtl`. The closed table is `ar`, `he`, `fa`, `ur`, with every region form
inheriting the script (`ar_SA`, `he_IL`, `fa_IR`, `ur_PK`, ...). A pack may
ship an explicit `direction` field, which wins over the table in either
direction (`he` + `"direction": "ltr"`, or `fr` + `"direction": "rtl"`); an
unknown value is rejected with the existing `invalid_value` skip reason.
Unknown locales and the empty string resolve to `ltr`.
`WorldI18n.direction()` / `WorldI18n.direction_for(locale)` resolve against the
currently discovered packs.

**Godot application.** `godot/ui_direction.gd` maps the resolved direction to
`Control.layout_direction` and applies it to a root. `main_menu.gd` calls it on
every locale change for:

- the menu root (`main_menu`);
- the Settings overlay root;
- the slot-picker overlay root;
- the corrupt-save recovery overlay root.

Containers, option buttons, wrapped labels, and focus navigation inherit the
root direction, so the menu and its overlays mirror as a unit. Child anchored
controls are mirrored by the engine; the main-menu focus ring is positioned
from the focused control's rect and follows automatically.
`UiDirection.mirror_anchors()` remains the explicit fallback for a
hand-positioned control that stays outside an RTL root (the smoke unit-checks
it on a detached probe); `UiDirection.set_anchors_mirrored()` is the idempotent
LTR-restoring anchor helper, while `apply_standalone()` sets the layout
direction on a control directly under a CanvasLayer so Godot mirrors that
control's own anchors and its descendants without manual drift.

**World HUD/dashboard mirroring (2026-12-28).** `world_i18n.gd` exposes a
`locale_changed(locale)` signal from `set_locale()`. `world_placement.gd` parents
every world HUD, dashboard, chip, toast, button, minimap, time/save control, and
world modal Control under a full-rect `HudRoot` (`hud_root`) and re-applies
`UiDirection` through `_apply_ui_direction()` on every locale change. The HUD
panel moves top-left → top-right, the dashboard right → left, bottom-left tool
chips/minimap/save status mirror right while the build strip and time cluster
stay centred, and anchored cards/overlays/modal rows inherit RTL. Standalone
overlay legends (`land_value_overlay`, `pedestrian_overlay`, `zone_overlay`,
`service_overlay`, `tourism_markers`, `radius_preview`) plus the pause overlay,
controls help, performance HUD, data table, and photo gallery call
`apply_direction()` so their own CanvasLayer anchors and rows mirror and switch
back exactly. Existing bidi-safe text and `format_int`/`format_float` APIs are
unchanged, so numeric/token runs are never rewritten. No locale, direction, or
view state is persisted and no save field or checksum moves.

**Blueprint editor shell mirroring (2026-12-29).** `editor_i18n.gd` adds
`direction()` / `direction_for(locale)` using the shared `LanguagePacks`
resolver, plus a test-only direction override and pseudo text table.
`editor.gd` re-applies `UiDirection` through `_apply_direction()` on every
`_apply_locale()` / `L` toggle to the full-rect 2D shell (`_ui_root`), the
help/onboarding/objectives modal roots, the library popup, and every dialog
window (`ConfirmationDialog`, `FileDialog`, `OptionButton` popup) through the
new `UiDirection.apply_window()`. Anchored panels flip to the opposite edge and
HBox/Grid rows reverse; the three LineEdit fields and the coordinate/stats
readouts stay explicitly LTR so input and numeric runs remain readable. The 3D
volume, build grid, camera, selection/room overlays, and mirror-plane tool
semantics never read the direction, and no save/checksum/simulation path
changes. Editor string tables remain EN/DE only (pack discovery is not wired
into the editor yet); a future RTL editor locale resolves through the shared
table/override without per-widget code.

**Covered by the smokes.** `RTL_LAYOUT status=ok checks=85 dir=1 mirror=1
fallback=1 pseudo=1` (`scripts/smoke_rtl_layout.sh`) asserts the resolver above,
the pack override, RTL layout direction on the covered roots, automatic
mirroring of a representative top-left panel and bottom-right status line, and
no clipping in the Language, Volume, UI scale, and Mouse sensitivity rows at
100% and 150% scale. `RTL_WORLD_HUD status=ok checks=339 hud=1 dashboard=1
chips=1 toast=1 panel=1 switch=1 pad=1 layout=1 readonly=1 i18n=1`
(`scripts/smoke_rtl_world_hud.sh`) boots the real world at 1920×1080 under an
isolated data directory and checks EN baseline anchors/labels, a pack with
`"direction": "rtl"` plus a pseudo-RTL override table, mirrored HUD/dashboard,
strip/time/chips/minimap/save/toast/panels/legends, open events/research/catalog/
land-value/achievements/building/citizen/first-hour/pause-notifications roots,
representative no-overlap layout, keyboard/pad/focus/click hit-testing, photo
hide/restore, exact EN restoration, Latin fallback and LTR numeric runs, and
unchanged store checksums/save bytes. `RTL_EDITOR status=ok checks=802
root=1 mirror=1 modals=1 state=1 pad=1 layout=1 switch=1 readonly=1 i18n=1`
(`scripts/smoke_rtl_editor.sh`) boots the real editor at 1920×1080 with an
isolated data directory and checks EN/DE parity, exact direction-only
mirroring of shell panels/buttons/containers/library popup, help/onboarding/
objectives modals and dialog windows, preserved grid/line/mirror/volume/camera
state, keyboard/pad focus acceptance, pseudo-RTL bidi text with LTR
inputs/readouts at 100% and 150% scale, exact EN restoration, DE LTR parity,
a11y bounds/no-leak, and read-only state.

**Standalone editor mirroring (2026-12-18).** `settlement_editor.gd` and
`policy_editor.gd` call `UiDirection.apply_root()` on startup and on
`WorldI18n.locale_changed`, so their full-rect roots, columns, rows, panels,
buttons, lists, and dialogs inherit RTL while EN/DE stay LTR and restore exact
EN geometry. Numeric inputs and bridge-data fields (`apply_ltr_value()`) keep
coordinates, ids, names, roles, allowlists, seeds, rates, and tax values
readable left-to-right; localized pseudo-RTL text remains bidi-isolated.
Settlement release confirmation and policy saved-preset delete confirmation
open/close with the pad and Esc while selection, presets, and bridge checksums
stay read-only. `RTL_EDITORS status=ok checks=513 policy=1 settlement=1 rtl=1
en=1 pad=1 i18n=1` + `RTL_EDITORS_SMOKE OK` (`scripts/smoke_rtl_editors.sh`)
covers EN/DE baseline, an RTL pack plus pseudo-RTL table, explicit LTR pack
override, mirrored root/panels/rows/buttons, unchanged values/ids/numbers, pad
modal/confirm paths, EN geometry restoration, and unchanged bridge checksums.

**Connected settlement screen mirroring (2026-12-30).**
`settlement_screen.gd` applies `UiDirection.apply_root()` to its full-rect root
on startup and on `WorldI18n.locale_changed`, so the header, body columns,
list/detail panes, page/action bars, rows, buttons, and rename/picker/confirm
overlays mirror while EN/DE stay LTR and restore exact geometry. The rename
field stays LTR via `UiDirection.apply_ltr_value()`; settlement ids/names,
numbers, player names/roles, tax/projection values, and bridge codes remain
readable, and focus/pad/modal paths stay read-only. `RTL_SETTLEMENT_SCREEN
status=ok checks=1170 rtl=1 en=1 pad=1 values=1 readonly=1 i18n=1` +
`RTL_SETTLEMENT_SCREEN_SMOKE OK` (`scripts/smoke_rtl_settlement_screen.sh`)
covers EN/DE baseline/restore, RTL pack exact mirroring, pseudo-RTL bidi
values, explicit LTR pack override, pad/keyboard/picker/confirm paths, and
unchanged checksums.

**Standalone chat panel mirroring (2026-12-29).** `chat_panel.gd` resolves the
active locale and direction through `WorldI18n` (built-in EN/DE, loaded pack
codes, regional aliases, and a pack `direction` field), applies
`UiDirection.apply_root()` to the panel root on startup and on
`WorldI18n.locale_changed`, and restores exact EN/DE geometry. The transcript
and status rows, draft row, send button, and header overlay inherit RTL so the
row order and unread-badge anchor mirror. The draft `LineEdit`, character
counter, and unread badge stay explicitly LTR via `UiDirection.apply_ltr_value()`;
the raw transcript `RichTextLabel` stays explicitly LTR for layout and text
direction, and the badge anchor is mirrored/restored with
`UiDirection.set_anchors_mirrored()`. Player names, message bodies, sequence
keys, command payloads, error/unread/ignore behavior, and all
`CHAT_PANEL`/`CHAT_PANEL_FOCUS`/`CHAT_PANEL_GAMEPAD`/`CHAT_PANEL_VK`/
`CHAT_PANEL_A11Y`/`MP_CHAT_CATCHUP`/`CHAT_MUTE` markers stay unchanged.
`RTL_CHAT_PANEL status=ok checks=324 rtl=1 en=1 pad=1 input=1 a11y=1 i18n=1`
+ `RTL_CHAT_PANEL_SMOKE OK` (`scripts/smoke_rtl_chat_panel.sh`) covers EN/DE
baseline and restore, isolated pack direction overrides (`xx` RTL, `he` LTR
pack over `ar`), pseudo-RTL mirroring and bidi-isolated labels, LTR
input/badges/transcript, focus/pad/focus-ring, a11y names/roles, draft
validation/send, and local ignore/error/unread behavior.

**Benchmark and report screen mirroring (2026-12-31).** `bench_screen.gd` and
`playtest_capture.gd` apply `UiDirection.apply_root()` on startup and on
`WorldI18n.locale_changed`, mirroring report/playback/gate cards, toolbars,
columns, stage/help/issue rows, dialogs and dropdowns while graphs, numeric
data, file paths, route ids, timers, notes, inputs and status values stay
explicitly LTR. Locale changes refresh translations in place without resetting
report/form/export state; EN geometry restores exactly.
`RTL_BENCHMARK_SCREENS status=ok checks=2224 rtl=1 en=1 pad=1 layout=1 data=1
i18n=1` + `RTL_BENCHMARK_SCREENS_SMOKE OK`
(`scripts/smoke_rtl_benchmark_screens.sh`) covers EN/DE, RTL pack, pseudo-RTL,
explicit LTR pack override, keyboard/pad/action paths and exports.

**Standalone mod manager mirroring (2026-12-31).** `mod_manager.gd` mirrors its
root, columns, rows, toolbar/footer, status/detail/error areas and the child
content-mismatch overlay while pack ids, namespaces, versions, paths and
selection config strings remain LTR/verbatim. Existing developer English-only
labels and `MOD_MANAGER`/`MOD_REQUIRES`/`MOD_SELECTION` markers stay unchanged;
`RTL_MOD_MANAGER status=ok checks=1182 en=1 rtl=1 values=1 mirror=1 focus=1
selection=1 mismatch=1 restore=1 i18n=1` + `RTL_MOD_MANAGER_SMOKE OK`
(`scripts/smoke_rtl_mod_manager.sh`) covers EN/DE/LTR and RTL packs, focus/pad,
Save/Reset/Reload, mismatch refusal and exact EN restore.

**Multiplayer time-vote, placement, recipe, road-width and move panels (2026-12-26).**
`time_vote_panel.gd`, `placement_stats.gd` and the placement HUD root in
`mp_world_client.gd` resolve direction through `WorldI18n`/`UiDirection` on
startup and `locale_changed`; vote rows/buttons and placement HUD columns/cards
mirror while vote ids, ticks, counts, names, coordinates, hashes, costs and
checksums remain LTR-readable. The Wave 106 `recipe_ui_panel.gd`,
`road_width_ui_panel.gd` and `mp_move_ui_panel.gd` panels likewise mirror
their roots/rows/labels/buttons while placement ids/names, recipe ids, road
endpoints/widths, coordinates/rotations and status/error lines stay LTR and
localized labels remain bidi-isolated under pseudo-RTL. EN/DE geometry
restores exactly (buttons may resize for longer DE labels; exact EN geometry
returns), focus/keyboard actions (`D`, `=`, `-`, `R`) and a11y behavior are
unchanged under RTL. `RTL_MP_PANELS status=ok checks=4987 rtl=1 en=1 pad=1
layout=1 data=1 i18n=1` + `RTL_MP_PANELS_SMOKE OK`
(`scripts/smoke_rtl_mp_panels.sh`) covers RTL/LTR pack overrides, pseudo-RTL
bidi labels with an LTR-pseudo baseline, all five panels and their interaction
paths.

**Newer F1 dashboard panels (2026-12-25).** The sixteen newer F1 dashboard
sub-panels (`dashboard_index.gd`, `demand_panel.gd`, `budget_breakdown.gd`,
`happiness_breakdown_panel.gd`, `production_panel.gd`, `zone_mix_panel.gd`,
`zone_growth_panel.gd`, `district_budget_panel.gd`, `events_summary_panel.gd`,
`construction_queue_panel.gd`, `service_staffing_panel.gd`,
`age_roadmap_panel.gd`, `season_panel.gd`, `loans_panel.gd`,
`maintenance_panel.gd`, `advisor_panel.gd`) are explicitly re-applied by
`world_placement.gd::_apply_ui_direction()` on locale change and restored to
LTR. Rows, headers, action bars, filters, sort/status controls, confirmation
rows, and detail/contributor blocks mirror under inherited RTL while numeric
and data rows, totals, statuses, ids, paths, and TSV-oriented payloads keep
explicit LTR text flow (`Control.TEXT_DIRECTION_LTR`); the production search
and loan amount fields use `UiDirection.apply_ltr_value()` so caret and
alignment stay LTR. Physical Left/Right pad/key cycles (sort, filter, action
pair), mirror-wired horizontal focus neighbors, and collapsed chevrons
(`◂`/`▸` in RTL) are direction-aware; theme role replay keeps layout
direction, geometry, and data readability intact. `RTL_PANELS status=ok
checks=4915 panels=16 rtl=1 en=1 layout=1 data=1 focus=1 pad=1 theme=1
restore=1 i18n=1 readonly=1` + `RTL_PANELS_SMOKE OK`
(`scripts/smoke_rtl_panels.sh`) covers all sixteen panels with deterministic
fixtures, exact EN restore, focus/pad paths, light/dark theme replay, and
unchanged store checksums.

**Still LTR-only.** In-game chat wiring and every 3D label keep
`layout_direction = ltr` in this slice. They still need RTL translation review,
reviewed Arabic/Hebrew glyph coverage (the pack-font application path exists,
§11d), and a recorded RTL visual pass before any of them can be called
mirrored. The blueprint editor shell, connected settlement screen, standalone
chat panel, benchmark/report screens and mod manager are mirrored as
pseudo-RTL/English-label proxies; their RTL translation/glyph/visual pass
remains open.

**Pseudo-RTL.** `scripts/check_pseudo_locale.py --rtl` is the layout proxy:
words are reversed, vowels accented, the visible text is still padded to the
same 130% target, and the result is wrapped in bidi controls (`RLI RLM « ... »
PDI`). Placeholders survive byte-identically and their set is still checked
after reversal. It prints `PSEUDO_LOCALE_RTL editor=399 world=7982 content=34
long=14 dir=rtl status=ok`; the default LTR marker is unchanged. The world HUD
smoke loads the generated pseudo-RTL table over an RTL pack and verifies bidi
markers, intact numeric runs, and readable row/panel layout.

## 11d. Per-pack fonts (2026-12-12)

A pack can carry its own typography so a translation whose script the built-in
font does not cover is readable without rebuilding the client.

**Schema.** One pack file may declare any of:

```json
{
  "code": "fr",
  "font": "res://fonts/PackSans-Regular.ttf",
  "fonts": {
    "body": "res://fonts/PackSans-Regular.ttf",
    "display": "res://fonts/PackSans-Display.ttf"
  },
  "fallbacks": ["res://fonts/PackSans-Symbols.ttf"],
  "keys": { "base.ui.menu.title": "Villeforge" }
}
```

- `font` is a single path that covers both roles. `fonts` may instead set
  `body` and/or `display`; a missing display role inherits body. Up to four
  `fallbacks` paths are accepted.
- Every path must start with `res://`, must exist, and must load as a Godot
  `FontFile`. Paths are validated by `LanguagePacks` when the pack is read.
- An invalid entry is dropped with a warning. The pack's strings still load,
  and the pack carries `font_valid: false` plus `font_errors`
  (`<field>:missing|not_font|not_res|...`) for diagnostics and the smoke.
  The UI keeps the default font for the invalid role; it never crashes or
  blocks the menu.
- A pack without a font reports `font_valid: true` and an empty declaration.

**Application.** `godot/pack_fonts.gd` builds a `FontVariation` for the body
(and, when supplied, the display role) and sets it as the root `Theme`
default, the engine default-theme font, and `ThemeDB.fallback_font`. The
fallback chain is: explicit pack `fallbacks`, then the exact
`ThemeDB.fallback_font` captured on first apply. Missing glyphs therefore reach
the default font. `WorldI18n` applies the active pack on construction and on
every `set_locale()`; `reset()` restores the captured root theme, default theme
font, and fallback font, so a built-in locale or a no-font pack keeps today's
appearance byte-for-byte. The menu title opts into the `display` role; every
other surface inherits the body role. Pack fonts apply to the menu, world HUD,
dashboard, pause/settlement panels, and editor because they share the same
root theme.

**RTL.** `LanguagePacks.direction()` still owns direction. An RTL pack keeps
its font while `UiDirection` mirrors the covered menu and world HUD/dashboard
roots; numeric runs stay LTR inside the paragraph and Latin glyphs use the
fallback chain. This does not claim reviewed Arabic/Hebrew shaping, chat
mirroring, or a recorded visual pass.

**Test fixture.** `godot/tests/fonts/pack_test_body.ttf` and
`pack_test_display.ttf` are synthetic box-glyph fonts generated by
`scripts/gen_pack_test_font.py` (about 1.4 KB and 1.1 KB). The body font
deliberately contains only `A` and digits so the smoke can prove Latin
fallback; the display font contains `A` and `D`. `--json` replaces the size
lines with one deterministic compact JSON object (per-font base name, glyph
and codepoint counts, codepoint ranges, byte size, SHA-256; no paths or
timestamps), and `--output DIR` writes a throwaway copy elsewhere. Unknown
flags, duplicate options, `--json=VALUE`, and stray positionals exit 2 with a
bounded diagnostic on stderr.

`PACK_FONTS status=ok checks=60 apply=1 fallback=1 invalid=1 rtl=1 default=1`
(`scripts/smoke_pack_fonts.sh`) covers loader validity, menu/world/editor
application, the display role, missing-glyph fallback, RTL mirroring plus LTR
numeric runs and Latin fallback, default restoration, and an invalid path that
warns, reports the flag, and keeps the default.

## 11e. In-game hot reload (2026-12-12)

The pause menu's **Reload content packs** action (and `--hot-reload` for
developers) re-reads `user://languages` and the configured resource-pack stack
without a restart. String edits apply to the live HUD; a malformed pack, a bad
font, or an identity change refuses the whole reload and keeps the previous
table. The full contract lives in [[06 - Modding and Resource Packs]] §6.4;
`PACK_HOT_RELOAD status=ok checks=<n> tiles=1 strings=1 atomic=1 identity=1
remesh=1 noclockskip=1` (`scripts/smoke_pack_hot_reload.sh`) is the headless
gate.

## 11f. Pack-supplied number formats (2026-12-28)

A pack can override how `WorldI18n.format_int` / `format_float` separate digits
so a translated locale no longer has to accept EN defaults (DE keeps its
built-in `.`/`,` and 3-digit groups).

**Schema.** Optional top-level `number_format` object:

```json
{
  "code": "fr",
  "number_format": {"group": " ", "decimal": ",", "group_size": 3},
  "keys": { "base.ui.menu.title": "Villeforge" }
}
```

- `group` (default `","`), `decimal` (default `"."`), and `group_size`
  (default `3`, integer `1`–`4`) are optional; unknown fields are rejected.
- Each separator is either one printable non-digit, non-sign character
  (space, `.`, `,`, `'`, `_`, U+00A0, U+202F, ...) or one closed token:
  `none` (group only; disables grouping), `space`, `nbsp`, `narrow_nbsp`,
  `apostrophe`, `comma`, `dot`.
- `decimal` cannot be `none`/empty, and the resolved `group` and `decimal`
  must differ.

**Validation and fallback.** `LanguagePacks` validates the object when the pack
loads. Any malformed field rejects the whole object (no partial apply) with a
warning; the pack's strings still load, and the pack carries
`number_format_valid: false`, `number_format_errors`
(`number_format.<field>:invalid_type|empty|unknown_field|unknown_token|control|digit|sign|none_not_allowed|out_of_range|same_as_decimal`),
and an empty `number_format`. Formatting then falls back to the existing locale
defaults (DE `.`/`,`, otherwise `,`/`.`), including negative numbers, zero,
rounding, large values, NaN/unreadable fallbacks, and numbers inside localized
templates. A pack without the field is valid (`number_format_valid: true`).

**Resolution and lifecycle.** `LanguagePacks.number_format(locale, packs)`
(and `WorldI18n.number_format()` / `number_format_for(locale)`) resolves the
active pack by exact code, then language, otherwise the built-in default.
Built-in EN/DE output is unchanged. `WorldI18n.new`, `set_locale`, and
`reload_language_packs` follow the existing pack lifecycle: changing or removing
the active pack updates formatting on the next call/refresh, removal restores
the EN fallback and drops its strings, and an invalid pack never crashes or
partially applies. RTL direction and pseudo override tables are unchanged.
`ContentI18n` has no number formatter and stays out of this contract;
date/clock formatting is covered separately in §11g.

`PACK_NUMBERS status=ok checks=116 default=1 custom=1 negative=1 invalid=1
fallback=1 remove=1 i18n=1 readonly=1` (`scripts/smoke_pack_numbers.sh`) covers
built-in EN/DE, valid custom grouping/decimal/tokens/sizes, negative/zero/large/
rounding, invalid reasons plus fallback, reload/removal, localized-template use,
RTL/pseudo compatibility, and no pack/save/settings writes.

## 11g. Pack-supplied date and clock formats (2026-12-29)

A pack can override the shared date/clock token patterns used by the simulated
HUD day/clock cluster without changing the built-in EN/DE output. Save-slot
dates and save-status times are deliberately left on their existing inline
wall-clock/local-timezone display (filesystem `get_modified_time` and system
timezone bias are not deterministic save metadata).

**Schema.** Optional top-level `formats` object:

```json
{
  "code": "fr",
  "formats": {
    "date": "{day}/{month}/{year}",
    "time": "{hour}h{minute}",
    "datetime": "{day}.{month}.{year} {hour}:{minute}"
  },
  "keys": { "base.ui.menu.title": "Villeforge" }
}
```

- `date` accepts `{year}`, `{month}`, `{day}`; `time` accepts `{hour}`,
  `{minute}`, `{second}`; `datetime` accepts both sets. `year` is zero-padded
  to four ASCII digits and `month`, `day`, `hour`, `minute`, `second` to two.
- Fields are optional and omitted fields keep the locale default (`date`
  `{year}-{month}-{day}`, `time` `{hour}:{minute}`, and `datetime` composed as
  the resolved `date + " " + time` when omitted). Built-in EN and DE defaults
  keep the existing ISO date and 24-hour clock output.
- A pattern must be 1–80 characters with at least one allowed token, no
  control characters, and no malformed or unknown `{...}` tokens; literal text
  (including bidi marks) passes through unchanged. Numeric runs stay ASCII/LTR
  inside RTL templates.

**Validation and fallback.** `LanguagePacks` validates `formats` when the pack
loads. Any invalid pattern or field rejects the whole object (no partial apply)
with a warning; the pack's strings still load, and the pack carries
`formats_valid: false`, `formats_errors`
(`formats.<field>:invalid_type|empty|too_long|control|unclosed_token|malformed_token|unknown_token|no_tokens|unknown_field`,
or `formats:invalid_type`), and an empty `formats`. Formatting then falls back
to the locale defaults. A pack without `formats` is valid
(`formats_valid: true`).

**Resolution and lifecycle.** `LanguagePacks.formats(locale, packs)` (and
`WorldI18n.formats()` / `formats_for(locale)`) resolves the active pack by
exact code, then language, otherwise the built-in default. `WorldI18n.format_date`,
`format_time`, and `format_datetime` substitute only known tokens; `format_int` /
`format_float` keep their Wave 88 behavior. `world_placement.gd` formats the
HUD day/clock cluster from simulated `_game_seconds` via `format_time` (and
`time_controls.gd` formats the day with `format_int`). `set_locale`,
reload, startup discovery in `user://languages/`, and removal follow the
existing pack lifecycle: reloaded formats apply on the next call/refresh,
removal restores the EN fallback, and no save, settings, checksum, or
wall-clock simulated clock is added. RTL direction, pseudo override tables,
and number formatting are unchanged.

`PACK_DATES status=ok checks=163 default=1 override=1 reject=1 hud=1 rtl=1 i18n=1`
plus `PACK_DATES_SMOKE OK` (`scripts/smoke_pack_dates.sh`) covers built-in
EN/DE defaults, valid full/partial pack overrides including `{second}`,
invalid/wrong-type/unknown-token/unclosed/malformed/control/long patterns
with warnings and fallback, HUD day/clock integration, RTL/pseudo numeric-run
preservation, startup discovery, locale switches, reload/removal, and no
pack/save/settings writes.

## 11h. Language-pack details Copy / Export TSV (2026-12-22)

The Settings **Language** row has a focusable **Copy** / **Export TSV** pair.
Both read the modeled pack table and never write a pack, change the active
locale, or save settings; only the explicit export writes one file.

- Rows are fixed and deterministic, independent of the selected language,
  scroll, focus, or payload order: `builtin:en`, `builtin:de`, then each
  discovered pack (`pack:<code>`, sorted by code), then each skipped file
  (`skipped:<file>`, sorted by file name). The active locale marks its row
  `Enabled`; every other row is `Disabled`.
- Twelve localized columns: ID, Name, Code, Source (Built-in / User pack /
  Skipped), Path (`res://world_i18n.gd` or `user://languages/<file>.json`),
  Version, Direction, Keys, Complete (percent of English keys present),
  Missing (English keys the row lacks), State, and Reason (invalid
  font/number/date declarations, or the skip reason).
- Absent values are `—` plus a localized `[Missing: <reason>]`; a skipped file
  reports `Pack did not load` and its reason instead of inventing a key count.
- Cells escape backslashes, tabs, carriage returns, and newlines (`\\`, `\t`,
  `\r`, `\n`) so the 12-column shape survives; lines end in LF and the text
  ends with one trailing newline.
- Copy records the exact text and goes through the injectable clipboard seam;
  a headless run reports the unavailable clipboard instead of pretending to
  write. Export writes `user://exports/language_packs.tsv` atomically (`.tmp`
  sibling plus rename), overwrites only on success, and refuses more than
  1,024 rows or 1 MiB with a bounded status.
- EN/DE header, summary, Missing reasons, status, and a11y names are bounded
  (120/240 characters).

`LANGUAGE_PACKS_EXPORT status=ok checks=32 copy=1 export=1 full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`
(`scripts/smoke_language_packs_export.sh`) covers the full row order and
independence from selection/scroll/payload order, escaping, Missing reasons,
empty refusal, row/byte caps and IO refusal, the focus ring and D-pad routing,
EN/DE text, and unchanged pack files, settings, and locale.

### Wave 94 localization additions (2026-12-20)

Wave 94 adds EN/DE strings under `base.ui.production.*`, `base.ui.service_staffing.*`, `base.ui.locate.*`, `base.ui.events.*`, `base.ui.maintenance.*`, `base.ui.budget.sort.*`, `base.ui.happiness.*`, `base.ui.zone_mix.*`, `base.ui.season.*`, `base.ui.age_roadmap.*`, `base.ui.minimap.*`, `base.ui.zone_growth.*`, and `base.ui.photo.gallery.*`, plus 12 `base.editor.controls.filter.*` editor keys (editor table **357** keys) and localized Copy details strings in the blueprint browser's inline EN/DE table. Content stays at 34 keys. The world table holds **5293** keys with EN/DE parity; the Wave 94 locale floors are `editor=357`, `world=5293`, `content=34`. The new labels, status/live-region text, and a11y names/descriptions stay within the 120/240-character pseudo-expansion bounds.


### Wave 95 localization additions (2026-12-21)

Wave 95 adds EN/DE strings under `base.ui.achievements.*`, `base.ui.loans.*`, `base.ui.demand.*`, `base.ui.advisor.*`, `base.ui.build_catalog.*`, `base.ui.building_detail.*`, `base.ui.minimap.*`, `base.ui.chat.*`, `base.ui.server_status.*`, `base.ui.dashboard.index.*`, and `base.ui.time_vote.*` (plus bounded citizen-detail a11y copy), with EN/DE parity and pseudo-locale 120/240 bounds. Editor gains `base.editor.library.*` copy-hash keys (editor table **365** keys); content stays at 34 keys. The world table holds **5968** keys; Wave 95 floors are `editor=365`, `world=5968`, `content=34`.


### Wave 96 localization additions (2026-12-21)

Wave 96 adds EN/DE strings under `base.ui.bus.editor.*`, `base.ui.district_panel.*`, `base.ui.policy_editor.*`, `base.ui.photo.gallery.*`, `base.ui.menu.slots.*`, `base.ui.menu.settings.*`, `base.ui.campaign.*`, `base.ui.notifications.sort.*`, `base.ui.research.sort.*`, `base.ui.data_table.sort.*`, and `base.ui.events.sort.*` with EN/DE parity and pseudo-locale 120/240 bounds; the mod-manager detail export stays English-only per GD-03. No editor keys were added (editor table stays **365** keys) and content stays at 34 keys. The world table holds **6428** keys; Wave 96 floors are `editor=365`, `world=6428`, `content=34`.

### Wave 97 localization additions (2026-12-22)

Wave 97 adds EN/DE strings under `base.ui.time_vote.*` (time-vote Copy/Export), `base.ui.settlement_screen.export.*` (settlement-screen Copy/Export), and the sort rows `base.ui.debt.sort.*`, `base.ui.maintenance.sort.*`, and `base.ui.season.sort.*`, with EN/DE parity and pseudo-locale 120/240 bounds. The photo thumbnail cache and blueprint dependency activation reuse existing strings, so no editor keys were added (editor stays **365**) and content stays at 34 keys. The world table holds **6564** keys; Wave 97 floors are `editor=365`, `world=6564`, `content=34`.

### Wave 98 localization additions (2026-12-22)

Wave 98 adds EN/DE strings under `base.ui.settlement_editor.export.*`, `base.ui.notifications.export.*`, `base.ui.age_roadmap.sort.*`, `base.ui.happiness.sort.*`, `base.ui.bus.lines.*`, `base.ui.advisor.history.*`, and the workshop-recipe labels in the production panel, with EN/DE parity and pseudo-locale 120/240 bounds. The editor texture-atlas pass and the photo cache sweep added no UI strings. No editor keys were added (editor stays **365**) and content stays at 34 keys. The world table holds **6762** keys; Wave 98 floors are `editor=365`, `world=6762`, `content=34`.

### Wave 99 localization additions (2026-12-22)

Wave 99 adds EN/DE strings under `base.ui.bus.lines.sort.*` (bus lines sort), `base.ui.district_policy.*` (policy editor Copy/Export), `base.ui.minimap.legend_export.*`, `base.ui.placement_stats.*`, `base.ui.camera.export.*`, `base.ui.chat.export*`, `base.ui.overlay_palette.*`, `base.ui.advisor.history.sort.*`, `base.ui.events_summary.sort.*`, `base.ui.demand.sort.*`, keybind-profile export strings, and `base.ui.language_packs.export.*`, with EN/DE parity and pseudo-locale 120/240 bounds. No editor keys were added (editor stays **365**) and content stays at 34 keys. The world table holds **7154** keys; Wave 99 floors are `editor=365`, `world=7154`, `content=34`.

### Wave 100 localization additions (2026-12-22)

Wave 100 adds EN/DE strings for the server status Copy/Export, resource packs Copy/Export and sort, mod selection export, keybind conflicts export and sort, stalled sites export, controls help export, objective card export (in the editor table under its existing `base.editor.*` namespace), color mode export, photo mode settings export, bug bundle export, first-hour guide export, and language/keybind export surfaces, with EN/DE parity and pseudo-locale 120/240 bounds. The editor table grows to **399** keys and content stays at 34. The world table holds **7556** keys; Wave 100 floors are `editor=399`, `world=7556`, `content=34`.

### Wave 101 localization additions (2026-12-23)

Wave 101 adds the Dark/Light theme strings (`base.ui.menu.settings.theme*` and the accessibility hint) in EN and DE, with EN/DE parity and pseudo-locale 120/240 bounds. The design-system migrations added no other user-facing keys, and content stays at 34. The editor table stays at **399** keys. The world table holds **7560** keys; Wave 101 floors are `editor=399`, `world=7560`, `content=34`.

### Wave 102-103 localization additions (2026-12-23)

Wave 102-103 adds the High contrast theme label and its accessibility hint, plus strings for the pack theme, light-mode surface fixes and theme matrix, with EN/DE parity and pseudo-locale 120/240 bounds. Editor keys grew with the objective-card migration (editor stays **399**) and content stays at 34. The Wave 102-103 world floor held with `editor=399` and `content=34`; the world table grew to **7,586** keys in Wave 104 and to **7,638** keys in Wave 105 (below).

### Wave 104 localization additions (2026-12-25)

Wave 104 adds EN/DE strings for the world live-pack HUD status and the placement-preview live price tag (`base.ui.hud.live_pack`, `base.ui.placement_stats.live_price`), with EN/DE parity and pseudo-locale 120/240 bounds; the live-pack refusal modal reuses `base.ui.modal.cannot_place` with the bridge's raw refusal message. It also adds 22 EN/DE strings under `base.ui.production.recipe.*` for the F1 workshop Recipe action, switch status/live copy, bounded a11y name/description, and localized bridge refusal reasons, with EN/DE parity and pseudo-locale 120/240 bounds. The earlier Wave 104 merges (editor remesh guard, road-width capacity, UI smoke registry, opt-in multiplayer time-vote path, Wave 94–103 bug-hunt docs [[110 - Bug Hunt Findings]], remaining F1 theme-matrix coverage, sparse editor remesh/thumbnail skip, bridge-wide Q-129 read-only freeze, multiplayer placement-tool move wiring, near/compact placement queries, bridge live-pack pricing, newer F1 RTL panels, focus-audit extension, and text-input/hotkey isolation) reuse existing strings and add no keys. No editor keys were added (editor stays **399**) and content stays at 34 keys. The world table held **7,586** keys in Wave 104; that floor was superseded by Wave 105 below. The current Wave 105 floors are `editor=399`, `world=7638`, `content=34`; `LOCALE_CHECK editor=399 world=7638 content=34 missing_de=0 status=ok`, pseudo `PSEUDO_LOCALE editor=399 world=7638 content=34 long=14 status=ok`, and RTL pseudo `PSEUDO_LOCALE_RTL editor=399 world=7638 content=34 long=14 dir=rtl status=ok`.

### Wave 105 localization additions (2026-12-25)

All Wave 99–104 floor statements above are historical; the current pinned floors are **399 / 7,982 / 34**.

Wave 105 adds 52 EN/DE strings under `base.ui.mod_live_pack.*` for the mod-manager single-live-pack section: rows and counts, invalid/refusal copy, catalog status/error, selection preview and applied state, Apply/Cancel actions, status/live announcements, bounded a11y names/descriptions, and focus labels. EN/DE parity and placeholder sets match; all values stay within the 120-character pseudo-expanded bound (pseudo-locale 120/240 contract; a11y descriptions are additionally bounded at runtime). Editor keys stay at **399** and content at **34**. The world table holds **7638** keys; Wave 105 floors are `editor=399`, `world=7638`, `content=34`; `LOCALE_CHECK editor=399 world=7638 content=34 missing_de=0 status=ok`, pseudo `PSEUDO_LOCALE editor=399 world=7638 content=34 long=14 status=ok`, and RTL pseudo `PSEUDO_LOCALE_RTL editor=399 world=7638 content=34 long=14 dir=rtl status=ok`. The compact icon-first HUD rework adds 5 EN/DE strings (`base.ui.hud.compact.mayor`, `.compact.architect`, `.compact.city`, `.details.show`, `.details.hide`), raising the floor at that step to **7,643** (pseudo-locale LTR/RTL and 120/240 bounds green; superseded by the Wave 106 additions below).

### Wave 106 localization additions (2026-12-26)

Wave 106 Task 2 adds 40 EN/DE strings under `base.ui.mp_recipe.*` for the connected multiplayer workshop-recipe panel (title/labels, recipe names, hint, Prev/Next/Apply/Cancel, tooltips, idle/pending/accepted/refused status, and bounded a11y names/descriptions); EN/DE parity and placeholders match, all values stay within the 120-character pseudo-expanded bound, and the world floor at that step is **7,683** (`LOCALE_CHECK editor=399 world=7683 content=34 missing_de=0 status=ok`). Task 3 adds 45 EN/DE strings under `base.ui.mp_road_width.*` for the connected road-width panel (road/width labels, controls, tooltips, pending/unchanged/refused status, and bounded a11y copy), raising the floor at that step to **7,728** (`LOCALE_CHECK editor=399 world=7728 content=34 missing_de=0 status=ok`); editor stays 399 and content 34.

Task 4 adds 87 EN/DE strings under `base.ui.content_browser.*` for the standalone read-only content browser (title/help, kind selector, pack header and base state, page status/controls, rows, detail meta/missing/error/truncated, tooltips, and bounded a11y names/descriptions). EN/DE parity and placeholders match, all values stay within the 120-character pseudo-expanded bound (pseudo `PSEUDO_LOCALE editor=399 world=7815 content=34 long=14 status=ok`, RTL `PSEUDO_LOCALE_RTL editor=399 world=7815 content=34 long=14 dir=rtl status=ok`), and the world floor at that step is **7,815** (`LOCALE_CHECK editor=399 world=7815 content=34 missing_de=0 status=ok`); editor stays 399 and content 34. Task 5 adds 45 EN/DE strings under `base.ui.content_browser.*` (search/filter placeholder/tooltip/status/truncation, Copy/Export labels/tooltips, localized copy/export status and failure reasons, and bounded a11y names/descriptions) plus 5 under `base.ui.mod_live_pack.*` (mod-manager Content browser launch label/tooltip/a11y name+description/focus). That brings `base.ui.content_browser.*` to 132 keys and `base.ui.mod_live_pack.*` to 57 keys. EN/DE parity and placeholders match; all values stay within the 120-character pseudo-expanded bound (pseudo `PSEUDO_LOCALE editor=399 world=7865 content=34 long=14 status=ok`, RTL `PSEUDO_LOCALE_RTL editor=399 world=7865 content=34 long=14 dir=rtl status=ok`), and the world floor at that step is **7,865** (`LOCALE_CHECK editor=399 world=7865 content=34 missing_de=0 status=ok`); editor stays 399 and content 34.

Task 6 adds 2 `base.ui.heatmap.*` keys for the F7 land-value heatmap (world table 7,865 → 7,867; 40 heatmap keys total). Task 7 adds 47 EN/DE strings under `base.ui.land_value.inspector.*` for the read-only land-value cell hover/click inspector (title/state/placement/coordinate/score/rent rows, 11 signal labels, bands, missing reasons/markers, Pin/Unpin/Close labels+tools, hints, bounded a11y names/descriptions, and hover/pin/unpin/closed announcements). EN/DE parity and placeholders match; all values stay within the 120-character pseudo-expanded bound (pseudo `PSEUDO_LOCALE editor=399 world=7914 content=34 long=14 status=ok`, RTL `PSEUDO_LOCALE_RTL editor=399 world=7914 content=34 long=14 dir=rtl status=ok`), and the world floor at that step is **7,914** (`LOCALE_CHECK editor=399 world=7914 content=34 missing_de=0 status=ok`); editor stays 399 and content 34.

Task 15 adds 4 EN/DE keys under `base.ui.menu.slots.*` (`pack_badge`, `pack_badge_no_version`, `export.column.pack`, `export.missing.pack`) for the save-slot sidecar content-pack badge/a11y/TSV column and Missing reason, raising the floor at that step to **7,918** (`LOCALE_CHECK editor=399 world=7918 content=34 missing_de=0 status=ok`). Task 11 adds 55 EN/DE strings under `base.ui.mp_move.*` for the opt-in multiplayer building-move panel (title/labels, Prev/Next, -X/+X/-Z/+Z, Rotate 90°, Apply/Cancel, tooltips, idle/pending/accepted/unchanged/refused/select-refused status, and bounded a11y names/descriptions, plus `a11y.rotation_unknown`), raising the floor at that step to **7,973** (`LOCALE_CHECK editor=399 world=7973 content=34 missing_de=0 status=ok`). Task 14 adds 9 EN/DE `base.ui.move.*` keys (`multi_chip_ready`, `multi_chip_blocked`, `multi_a11y`, `multi_done`, `multi_undone`, `selection_added`, `select_incomplete`, `tooltip`, `tooltip_incomplete`) for Shift-click/drag-box multi-select batch move, one-undo, tooltip, and bounded a11y (20 `base.ui.move.*` keys total), raising the floor to **7,982** (`LOCALE_CHECK editor=399 world=7982 content=34 missing_de=0 status=ok`). Task 8 (tracked crime safety), Tasks 9–10 (checksum cache/completion gate), Tasks 16–18 (benches/UI audits) add no locale keys.

**Current pinned floors:** `editor=399`, `world=7982`, `content=34`. Current gate output: `LOCALE_CHECK editor=399 world=7982 content=34 missing_de=0 status=ok`; pseudo LTR `PSEUDO_LOCALE editor=399 world=7982 content=34 long=14 status=ok` and pseudo RTL `PSEUDO_LOCALE_RTL editor=399 world=7982 content=34 long=14 dir=rtl status=ok`. All Wave 106 values stay within the 120-character pseudo-expanded bound with EN/DE parity and matching placeholders; editor stays 399 and content 34. Pseudo-RTL coverage for the recipe, road-width, and move panels is pinned by `RTL_MP_PANELS status=ok checks=4987 rtl=1 en=1 pad=1 layout=1 data=1 i18n=1` (`scripts/smoke_rtl_mp_panels.sh`).

## 12. Testing and CI

- **Missing-key lint:** every `*_key` reference exists in English.
- **Duplicate-key lint:** no duplicate keys in a namespace.
- **Placeholder lint:** placeholders match across languages.
- **Pseudo-localization:** `scripts/check_pseudo_locale.py` generates accented, 130%-length text, preserves placeholders, checks EN/DE parity, and enforces a 120-character limit with a long-string allowlist. It is wired into default `scripts/check_locale.sh` and prints `PSEUDO_LOCALE editor=399 world=7982 content=34 long=14 status=ok`. RTL world mirroring is gated by `scripts/smoke_rtl_world_hud.sh` (`RTL_WORLD_HUD ...`); editor shell mirroring by `scripts/smoke_rtl_editor.sh` (`RTL_EDITOR ...`); standalone settlement/policy editor mirroring by `scripts/smoke_rtl_editors.sh` (`RTL_EDITORS ...`); connected settlement screen mirroring by `scripts/smoke_rtl_settlement_screen.sh` (`RTL_SETTLEMENT_SCREEN ...`); the sixteen newer F1 dashboard panels by `scripts/smoke_rtl_panels.sh` (`RTL_PANELS ...`).
- **CI guard:** `scripts/smoke_pseudo_guard.sh` runs the gate at `--max-length 120`, re-runs its self-test, and prints `PSEUDO_GUARD status=ok max_length=120`. The Content validation job runs it, so a new over-long or parity-breaking string fails the PR instead of only the release checklist.
- **German UI pass:** screenshots of the main menus, build tools, city dashboard, and notifications.
- **Plural tests:** 0/1/2/many for counts.
- **No hard-coded strings:** a lint/review rule for GDScript/Rust UI code.
- **Language-pack load test:** a mod adds a new locale and the UI switches to it.

### Locale check JSON mode (2026-12-21)

`scripts/check_locale.sh --json` prints exactly one compact JSON object on
stdout and nothing else:

```json
{"status":"ok","editor":399,"world":7982,"content":34,"missing_de":0,"missing_en":0}
```

It covers the same static three-table audit as the text summary (EN/DE parity
both ways, per-file floors, empty values, duplicate keys, placeholder parity),
but not the pseudo-locale gate, which keeps its own
`scripts/check_pseudo_locale.py --json` report. A failing table prints
`{"status":"error","code":"locale_check_failed","message":"..."}` and exits 1;
strict argument errors (duplicate `--json`, `--json=VALUE`, unknown flags, a
second positional, or `--json` combined with `FILE`/`--self-test`) print
`{"status":"error","code":"invalid_arguments","message":"..."}` plus a bounded
stderr line and exit 2. Messages are bounded and sanitized against the checkout
root; text mode and its `LOCALE_CHECK ...` / `PSEUDO_LOCALE ...` markers are
byte-identical. `--self-test` runs both phases on throwaway fixtures and ends
with `LOCALE_JSON_SELFTEST cases=10 status=ok`; `--root DIR` is the documented
test-only override for fixture tables.

### Standalone UI smoke runner JSON output (2026-12-21)

`scripts/run_standalone_ui_smokes.sh` keeps its text contract (`SHARD SHARDS`
runs a shard, `--names` lists names) and adds `--json`, which prints exactly
one compact object on stdout:

```json
{"status":"ok","shard":0,"shards":180,"total":180,"ran":1}
```

`total` is the registry size and `ran` is the number of smokes the shard
executed. In JSON run mode each smoke's verbose output goes to stderr; a
failure stops the shard and keeps the smoke's exit code (`timeout` stays 124):
`{"status":"error","shard":0,"shards":180,"name":"smoke_x","exit":7}`.
`--names --json` prints `{"status":"ok","count":180,"names":[...]}` in registry
order, and a duplicate name prints
`{"status":"error","code":"duplicate_smoke","name":"..."}` with exit 1. Strict
arguments reject duplicate flags, `--json=VALUE`, unknown flags, non-numeric or
out-of-range shards, and extra positionals with a bounded stderr message and
exit 2. `--self-test` runs deterministic fixtures through the documented
test-only `TOWNSMITH_UI_SMOKE_FIXTURES` override and ends with
`UI_REGISTRY_JSON_SELFTEST cases=17 status=ok`.

## 13. Roadmap

| Phase | Work |
|---|---|
| Phase 0 | Decide format; create `en`/`de` tables; add missing-key lint |
| Phase 1 | Externalize editor UI strings; language selector; German pass on editor |
| Phase 2 | Externalize city UI, content names, notifications; German pass |
| Phase 5 | Localize benchmark UI and performance explanations |
| Phase 6 | Server messages as keys; per-player locale in multiplayer |
| Phase 7 | Mod language packs; manifest hashes; community translation flow |
| Phase 8 | Full German QA, pseudo-localization, text expansion pass |

## 14. Open questions

- **Q-079:** Which additional languages after German, and in what order?
- **Q-080:** Is voiceover in scope later, or subtitles only?
- **Q-081:** Community translation workflow: in-repo PRs, a translation platform, or mod-only packs?
- **Q-082:** Should the server enforce a language for logs/admin messages, or keep English only?

See [[09 - Open Questions]] and [[10 - Decisions]].

### Campaign screen-reader contract (2026-12-05)

The M0 objective panel is a read-only polite live region: it reports progress (`x/5`), the current objective, population, and an explicit founded/not-founded state, clamped to 160 characters. It is not a focus stop (`focus_mode = NONE`, `mouse_filter = IGNORE`) and rewrites its description only when the derived text changes. The panel title uses `base.ui.campaign.a11y.name`; founded state uses `base.ui.campaign.a11y.founded` / `.not_founded`. `CAMPAIGN_PANEL_A11Y status=ok checks=5` covers live mode, stable name, bounded description, focus policy, and no per-frame churn.
