---
title: Art Direction
project: Townsmith
status: draft
updated: 2026-12-26
tags:
  - townsmith
  - art
  - audio
---

# 13 — Art Direction

## 1. Visual identity

**Minecraft-inspired, Teardown-detailed.**

- **Chunky, readable silhouettes.** Buildings should be identifiable from the mayor's altitude by shape and roof line.
- **Material honesty.** Wood looks like wood, brick like brick, steel like steel. The player reads the construction to understand the building.
- **Warm, lived-in, optimistic.** Sunny streets, warm windows, gardens, smoke from chimneys. Problems are visible but solvable.
- **Not photoreal.** No ray-traced reflections, no film grain, no gritty desaturation. The look is stylized and clean.
- **Scale contrast is intentional.** 1 m terrain blocks give the Minecraft landscape; 10 cm building voxels give the first-person detail.

## 2. The 10 cm texture problem

At 10 cm, a 1 m wall is **10 voxels across**. If each voxel face uses a 16×16 texture, that is **160 texels per meter** — denser than many realistic games. The result can look noisy or "static" rather than Minecraft-like.

### Guidelines

| Surface | Treatment |
|---|---|
| Large walls | 16×16 texture, low contrast, mipmaps; pattern repeats at 1 m or 2 m |
| Floors | 16×16 with subtle variation; avoid high-frequency noise |
| Roofs | Larger pattern (tiles, shingles) across multiple voxels; use material color variation |
| Trim, doors, windows | Higher contrast; these carry readability |
| Foliage | Alpha-tested cards or chunky voxel leaves; no photoreal foliage |
| Glass | Separate transparent pass; keep it simple and readable |
| Metal | Flat color + roughness variation; no realistic reflections |

- **Limited palette:** 8–16 colors per material family. The Minecraft look comes from palette discipline, not texture resolution.
- **Mipmaps and anisotropic filtering** are mandatory; without them, distant buildings shimmer.
- **Per-voxel color variation** (subtle) can break repetition without a texture.
- **Resource packs** can replace textures; the base game must look good with flat colors alone.

> [!question] Q-026 — Texture resolution
> 16×16 per face is the default. 8×8 is a low-end/retro option; 32×32 is a resource-pack option. Test all three in the Phase 1 art pass.

## 3. Materials and palette

### Material families

| Family | Examples | Visual cues |
|---|---|---|
| Timber | Log, plank, beam, thatch | Warm browns, visible grain, irregular |
| Masonry | Stone, brick, plaster, tile | Cool grays, reds, mortar lines |
| Concrete | Poured concrete, reinforced, precast | Flat gray, seams, stains |
| Metal | Iron, steel, copper, aluminum | Cool grays, patina, rivets |
| Glass | Window, greenhouse, curtain wall | Transparency, reflections (simple) |
| Textiles | Carpet, curtain, awning | Saturated colors, soft patterns |
| Foliage | Leaves, grass, crops | Green/yellow variation, alpha |
| Water | River, canal, fountain | Animated normal/scroll, simple reflections |

### Palette by age

- **Wood:** warm browns, thatch yellow, clay red, off-white plaster.
- **Masonry:** brick red, limestone, slate, deep green accents.
- **Industrial:** soot black, rust, steel blue, brick, amber windows.
- **Modern:** concrete gray, glass blue-green, white, bold accents.
- **Information:** clean whites, solar blue, green roofs, warm LEDs.

- The palette should shift gradually; a city should look like it has layers of history.
- Avoid a single global color filter. Age is expressed through materials, not grading.

### Structural progression

| Stage | Visual language |
|---|---|
| **Tent / lean-to** | Canvas, rope, rough poles; temporary, low silhouette |
| **Timber shed** | Rough planks, posts, shingle/thatch roof; visible joinery |
| **Wood house** | Timber frame, clapboard, pitched roof, small windows; 2–3 stories |
| **Stone house** | Thick walls, small openings, stone lintels, slate roof; heavy silhouette |
| **Half-timber** | Stone/plaster ground floor, exposed timber upper floors, overhangs; 3–4 stories |
| **Brick** | Repeated bays, pilasters, tall windows, cornices; 4–6 stories |
| **Reinforced concrete** | Flat slabs, repeated floors, cantilevers, parking podiums; 20+ stories |
| **Steel/glass** | Thin frame, curtain wall, reflective facade, exposed structure; 40+ stories |
| **Composite supertall** | Tapered form, core, wind bracing, sky lobbies, crown |

- **Material honesty:** load-bearing stone looks heavy; timber shows its frame; steel shows its slenderness; glass reflects sky and lights at night.
- **Structure should be legible** from the silhouette: a timber house should not look like a concrete tower with wood paint.
- **Glass facades** need readable mullions, reflections, and interior light; avoid a flat transparent box.
- **Age layers:** a stone ground floor with a timber upper is a visible story, not a texture swap.

## 4. Lighting

- **Sun + sky:** a simple directional sun, sky ambient, and a soft shadow map.
- **Ambient occlusion:** per-vertex AO in the voxel mesher is the most important visual cue. Without it, voxel buildings look flat.
- **Interior light:** emissive windows and lamps; no dynamic voxel light propagation in v1.
- **Night:** warm windows, streetlights, cool moonlight; avoid pitch black.
- **Weather:** clear, overcast, rain, snow (later); simple particle effects.
- **Post-processing:** minimal. Maybe SSAO, color grading, and a subtle vignette. No heavy bloom or lens flares.

> [!question] Q-027 — Voxel lighting
> Dynamic torch/lamp propagation is a post-v1 feature. v1 uses emissive materials and baked/vertex lighting.

## 5. World and living world art

The open world is a major part of the visual identity. It should feel like a place, not a backdrop.

### Biomes

| Biome | Palette | Landmarks |
|---|---|---|
| **Forest** | Deep greens, brown bark, moss | Dense trees, clearings, logging camps |
| **Plains** | Warm grass, wheat, wildflowers | Farms, windbreaks, distant hills |
| **Hills** | Rock, scrub, terraced slopes | Mines, switchback roads, lodges |
| **Coast** | Sand, blue-green water, weathered wood | Fishing huts, docks, salt air |
| **River valley** | Lush green, reeds, stone | Bridges, mills, irrigation |

- Transitions should be gradual; biome edges are blended with terrain and vegetation, not hard seams.
- Each biome needs a distinct silhouette at a glance, not just a color swap.

### Trees, crops, and animals

- **Trees:** voxel-generated or authored props; species must be readable by silhouette (oak, pine, birch, fruit tree). Use LOD/impostors beyond ~100 m; instanced near the camera.
- **Crops:** field plots with visible growth stages; use instanced meshes or a shader-driven field, not individual plants. Seasonal colors: green → gold → stubble → snow.
- **Livestock/wildlife:** stylized low-poly models with readable silhouettes; not voxel-built (too heavy for animation). Deer, boar, rabbits, wolves, cows, chickens, sheep.
- **Hunting:** avoid gore; use stylized reactions, tracks, and carry poses.
- **Logs and goods:** visible stacks, carts, and carrying animations make the primary industries legible.

### Early settlement kit

- **Lumber camp:** log pile, sawbuck, stump field, saplings in neat rows.
- **Farm:** barn, silo, scarecrow, fences, crop rows, a cart.
- **Hunting lodge:** antlers, pelts, drying rack, a trail into the woods.
- **Well and market:** the first civic buildings; they should feel like a village, not a city.

### Seasons

- **Spring:** blossoms, muddy roads, planting.
- **Summer:** full green, long light, harvest prep.
- **Autumn:** orange/red leaves, golden fields, harvest.
- **Winter:** snow cover, bare trees, smoke, short days.
- Seasonal palette shifts should be gradual and readable; snow should not hide the voxel detail entirely.
- Resource packs can override seasonal textures; the base game must still read.

### Performance rules

- Instanced trees/crops near the camera; impostors beyond.
- No individual grass blades; use terrain textures and clumps.
- Wildlife and livestock are low-poly with shared skeletons.
- Seasonal changes are material/texture swaps, not new meshes.

## 6. Readability at distance

- **Silhouette first:** roof shape, chimneys, towers, signage.
- **Color second:** material family and age.
- **Detail last:** windows, trim, props.
- **LOD must preserve silhouette and dominant color.** A distant bakery should still read as a bakery.
- **Impostors:** baked billboards with alpha; fade between LODs to hide popping.
- **Avoid visual clutter:** too many props at city scale becomes noise. Use them where the player looks.

### 6.1 Construction sites

A construction site must read as **work in progress**, not a missing building.

- **Scaffolding, cranes, fences, material piles, and partial geometry** make the phase legible from the mayor camera.
- Build the building progressively: foundation → frame → envelope → interior fit-out. Do not hide the whole structure behind a generic “under construction” box.
- **Age-specific equipment:** hand tools and timber scaffolds in the wood age; cranes and steel in the industrial age; glass lifts and safety systems in the modern age.
- **Workers and trades** are visible near the camera: carpenters, masons, electricians, plumbers, inspectors. At distance, show aggregate activity and site silhouettes.
- **No occupancy cues** until commissioning: no smoke, lights, residents, or production from a partially built structure.
- **LOD:** full scaffolding and crews near the camera; simplified frames/impostors at distance; no popping between states.
- **Audio:** sawing, hammering, engines, reversing beeps, and site chatter; mix by distance and camera altitude.
- **Performance:** instance scaffolding/props, cap active construction effects, and use LOD; construction must fit the 1M benchmark scenes.

### 6.2 Underground spaces

- **Cellars and basements:** rough stone/brick/concrete walls, low ceilings, storage, boilers, pipes; warm artificial light.
- **Underground parking:** concrete columns, painted bays, ramps, ventilation ducts, fluorescent lighting, fire equipment.
- **Cutaway/visibility:** underground rooms are hidden by terrain until entered or viewed in a cutaway/blueprint mode; no floating underground geometry.
- **Lighting:** no sky contribution; use local fixtures, emissive signs, and practical lights. Keep shadow cost bounded.
- **Sound:** muffled street noise, drips, HVAC hum, garage echoes.
- **Readability:** stairs/elevators/ramps should be obvious; players should never get lost in a basement.

## 7. UI and UX art

- **City-builder dashboard:** clear hierarchy, readable numbers, trends.
- **Dark, light, and high-contrast themes.** Dark is the default for long
  sessions; light and high contrast are the accessibility variants. All ship in
  §7.1, and the five colour modes and UI scale layer on top of the active theme.
- **Colorblind-safe overlays:** use patterns, icons, and labels, not just red/green.
- **Scalable text:** 100–200% UI scale; no fixed pixel fonts.
- **F1 dashboard at 200%:** all sixteen newer F1 panels are audited in the real dashboard scroll column at 960x540 logical in EN/DE/pseudo, including populated rows, actions, search/filter/sort controls, and confirm/borrow footers; long dynamic row labels and zero-alpha live regions clip/ellipsis instead of widening the column, and every focusable control and the bottom hint stay reachable (`LAYOUT_200_PANELS status=ok panels=16 checks=<n> en=1 de=1 pseudo=1 scroll=1 focus=1 actions=1 footers=1 restore=1 overflow=0`; docs/102, `scripts/smoke_layout_200.sh`). The Wave 106 content browser and recipe / road-width / building-move panels are also audited at 200% in EN/DE/pseudo (`LAYOUT_200_WAVE106 status=ok panels=4 checks=170 en=1 de=1 pseudo=1 focus=1 actions=1 overflow=0`).
- **Icons:** simple, consistent, 2 px strokes; material icons match the palette.
- **Blueprint cards:** thumbnail, name, age, capacity, cost, class, tags.
- **Build tool:** ghost preview, green/red validity, cost tooltip, rotation gizmo.
- **Diegetic elements:** street signs, shop signs, district names; keep them optional.
- **No UI noise:** hide advanced stats behind a tooltip or an "info" toggle.

### 7.1 Design system foundation

The shared UI foundation is `godot/ui_theme.gd`, applied by the `UiTheme`
autoload (`get_tree().root.theme = UiTheme.build()`). Three token sets share one
component factory: the default **dark** dashboard, the **light** accessibility
variant from §7's "Default to dark for long sessions; light for accessibility",
and a **high contrast** maximum-contrast variant on pure black/white surfaces.
`mode()`/`set_mode("dark"|"light"|"high_contrast")` select the active set,
`build()` follows it, `build_dark()`/`build_light()`/`build_high_contrast()` are
explicit, and the autoload's `apply_mode()` re-applies the root theme live. The
choice persists as `[accessibility] ui_theme` in the active profile (Settings
**Theme** row: Dark / Light / High contrast; preview live, Save persists, Cancel
restores, Reset defaults returns Dark). It is a **fallback** theme: existing
per-control `add_theme_*_override` calls keep winning, and surfaces migrate to
the tokens one panel at a time. Migration is visual only: it must not change
control structure, focus order, text, or behavior.

**Palette (dark dashboard)**

| Token | Hex | Role |
|---|---|---|
| `bg` | `#0E1318` | App background behind every surface |
| `surface` | `#151C23` | Default card / panel fill |
| `surface_alt` | `#1B242D` | Inputs, list rows, resting buttons |
| `surface_raised` | `#212C36` | Popups, hovered rows |
| `border` | `#2C3945` | Hairline borders and separators |
| `border_strong` | `#3A4A59` | Emphasised borders, scrollbar grabs |
| `text` | `#E8EDF2` | Primary text |
| `text_muted` | `#9AA7B4` | Secondary text (still AA) |
| `text_faint` | `#818D99` | Disabled / placeholder text (AA on text surfaces) |
| `accent` | `#E8B453` | Focus, selection, primary fills, large text |
| `accent_hover` | `#F3C56A` | Primary hover |
| `accent_pressed` | `#D19E3E` | Primary pressed |
| `on_accent` | `#1A1305` | Text/icons on an accent fill |
| `danger` | `#E06A5F` | Destructive actions and errors |
| `success` | `#62C186` | Positive status |
| `info` | `#6FB3E0` | Informational status |
| `focus` | `#F3C56A` | Focus indicator (pinned apart from accent) |

**Palette (light accessibility variant)**

| Token | Hex | Role |
|---|---|---|
| `bg` | `#F2EFE6` | Warm paper background behind every surface |
| `surface` | `#FFFDF8` | Default card / panel fill |
| `surface_alt` | `#ECE6DA` | Inputs, list rows, resting buttons |
| `surface_raised` | `#E0D8C8` | Popups, hovered rows |
| `border` | `#CDC4B1` | Hairline borders and separators |
| `border_strong` | `#A3977F` | Emphasised borders, scrollbar grabs |
| `text` | `#1B1915` | Primary dark ink |
| `text_muted` | `#5A544A` | Secondary text (still AA) |
| `text_faint` | `#6C655A` | Disabled / placeholder text (AA on text surfaces) |
| `accent` | `#8A5A00` | Same amber family, darkened for contrast |
| `accent_hover` | `#A56B00` | Primary hover |
| `accent_pressed` | `#6D4700` | Primary pressed |
| `on_accent` | `#FFF8EC` | Text/icons on an accent fill |
| `danger` | `#B3261E` | Destructive actions and errors |
| `success` | `#1E6B3A` | Positive status |
| `info` | `#1D5B8C` | Informational status |
| `focus` | `#6D4700` | Focus indicator |

**Palette (high contrast variant)**

| Token | Hex | Role |
|---|---|---|
| `bg` | `#000000` | Pure black background behind every surface |
| `surface` | `#000000` | Default card / panel fill |
| `surface_alt` | `#1A1A1A` | Inputs, list rows, resting buttons |
| `surface_raised` | `#262626` | Popups, hovered rows |
| `border` | `#FFFFFF` | Hairline borders and separators |
| `border_strong` | `#FFFFFF` | Emphasised borders, scrollbar grabs |
| `text` | `#FFFFFF` | Primary text (21:1 on surface and bg) |
| `text_muted` | `#CCCCCC` | Secondary text (13.1:1 on surface) |
| `text_faint` | `#A6A6A6` | Disabled / placeholder text (8.6:1 on surface, 7.15:1 on surface_alt) |
| `accent` | `#FFD60A` | Boosted amber: focus, selection, primary fills, large text |
| `accent_hover` | `#FFE45C` | Primary hover |
| `accent_pressed` | `#E6BE00` | Primary pressed |
| `on_accent` | `#000000` | Text/icons on an accent fill |
| `danger` | `#FF6B6B` | Destructive actions and errors |
| `success` | `#6BFF9E` | Positive status |
| `info` | `#7CC7FF` | Informational status |
| `focus` | `#FFFFFF` | Focus indicator |

Both dark and light sets clear WCAG AA: `text`, `text_muted`, and `text_faint`
≥ 4.5:1 on `surface` and `bg` (`text_faint` also clears `surface_alt`: 4.64:1
dark, 4.63:1 light), `on_accent` ≥ 4.5:1 on `accent`, and `accent`/`focus` ≥ 3:1
for large text and non-text UI. `text_faint` stays a visible step below
`text_muted` (1.38:1 dark, 1.30:1 light) so the hierarchy does not collapse. The
high contrast set goes further: primary `text` clears WCAG AAA (7:1) on
`surface` and `bg` (21:1), `text_muted` clears AAA (13.1:1), and `text_faint`
clears AAA on `surface` (8.6:1) and on `surface_alt` (7.15:1) while staying a
1.52:1 step below muted.

**Spacing** (px at 100% scale): `XS 4 · S 8 · M 12 · L 16 · XL 24 · XXL 32`.

**Radii:** `SMALL 6 · CARD 10 · MODAL 14`.

**Type scale** (px): `CAPTION 11 · SMALL 12 · BODY 14 · TITLE 16 · HEADING 20 · DISPLAY 28`.
`BODY` is the theme default; headings are per-control sizes until a panel
migrates.

**Component rules**

- **Buttons:** the neutral `secondary` style is the theme default.
  `primary`, `ghost`, and `danger` are available as `button_styles(kind)` /
  `button_colors(kind)` or the `PrimaryButton`, `GhostButton`, `DangerButton`
  type variations. Every kind has a 2 px focus ring; the accent-filled primary
  switches its ring to `on_accent` so it stays visible.
- **Focus:** a 2 px `focus` ring on buttons, inputs, check boxes, tabs, trees,
  lists, scrollbars, and rich text. Never remove focus styling.
- **Cards and panels:** `card()` has zero content margins, so the global Panel
  fallback cannot shift layout. `card_padded()` is for surfaces that own their
  padding; `modal()` is the dialog/popup surface.
- **Panel chrome:** `panel_header_style()` is the header strip (raised fill,
  one hairline bottom border, top-rounded corners), `panel_body_style()` is the
  padded body surface, and `apply_panel(panel)` applies the body to a
  `PanelContainer`. List rows use
  `row_style("normal" | "hover" | "focus" | "selected")`; `section_label(label)`
  configures a muted small heading and `close_button_style()` the compact close
  affordance.
- **Text fields:** `surface` fill with a 1 px `border`; focus swaps to a 2 px
  `focus` border. Read-only fields use `surface_alt`.
- **Accent discipline:** accent is reserved for focus, selection, primary
  fills, and large text. Body copy is `text`; `text_muted` is the secondary
  tone; `text_faint` is the disabled/placeholder tone and still clears AA on
  every text surface.
- **Contrast:** WCAG 2.1 AA is a headless contract (AAA for primary text in
  the high contrast variant). `text`, `text_muted`, and `text_faint` clear
  4.5:1 on `surface` and `bg` (`text_faint` also on `surface_alt`), `on_accent`
  clears 4.5:1 on `accent`, and accent/focus clear the 3:1 large-text and
  non-text floor.
- **Settings still apply on top:** UI scale multiplies the px tokens through
  `content_scale_factor`, and the colour-mode remaps (docs/102) keep
  overriding semantic widget colours.
- **Resource packs** may replace the theme (docs/06); these tokens are the
  default pack.
- **Theme variants:** the dark dashboard is the default; the light
  accessibility variant (`build_light()`) and the high contrast variant
  (`build_high_contrast()`) are the other token sets, selected by the Settings
  **Theme** row; the five colour-mode remaps (docs/102) and UI scale layer on
  top of whichever theme is active.

Scenes whose root is a Control inherit the root theme automatically. UI hosted
under a `CanvasLayer` or a non-Control node keeps its local styling until that
surface is migrated explicitly.

Headless evidence:

```bash
GODOT=/path/to/godot ./scripts/smoke_ui_theme.sh
# UI_THEME status=ok checks=<n> tokens=1 chrome=1 deterministic=1 contrast=1 autoload=1 controls=1 overrides=1 light=1 high_contrast=1
```

It pins every dark, light, and high contrast token, builds each theme twice and
requires identical item values, asserts WCAG AA in every mode (AAA for primary
text), checks the autoload themed the root, resolves common controls through
it, applies the light and high contrast themes live (styleboxes must differ
from dark and from each other) and restores dark, and proves per-control
overrides still win.

`godot/contrast_audit.gd` carries the WCAG row table for these surfaces;
`scripts/smoke_contrast_audit.sh` evaluates it in all five colour modes and all
three theme modes.

The **focus-ring audit** (`godot/focus_audit.gd`,
`scripts/smoke_focus_audit.sh`) enforces the focus component rule across 48
scenes and 673 focusable controls, including the newer standalone and F1
dashboard panels, the Wave 106 read-only content browser, and the multiplayer
recipe / road-width / building-move debug panels
(`FOCUS_AUDIT status=ok scenes=48 controls=673 rings=1 orphans=0`). Every focus style must be visible and non-zero and clear the
3:1 non-text contrast floor in Dark, Light, and High contrast (stylebox,
external focus-ring overlay, or custom-drawn indicator); controls behind
invisible or disabled containers and standalone node leaks fail
the run. Focus roles replay through `UiTheme.set_style_role`/`replay_roles`
(advisor, age roadmap, loans, maintenance, minimap, photo-mode actions, and the
controls-help root ring), with `UiTheme` slider focus rings and the standalone
policy editor's dark-surface focus fallback keeping every mode readable.

### 7.2 Migrated surfaces

The migration is visual only: control structure, focus order, text, and
behaviour are unchanged. Every surface group below draws its chrome, text, and
states from the `UiTheme` tokens instead of local literals. Each group lists its
scripts once.

| Surface group | Scripts |
|---|---|
| Main menu, Settings, and language packs | `main_menu.gd` |
| Save slots | `save_slots.gd` |
| HUD, build strip, clock, F1 dashboard shell, and sections index | `world_placement.gd`, `time_controls.gd`, `dashboard_index.gd` (the opt-in live-pack status line uses the existing HUD muted text role; the placement-preview live price tag uses the existing card value role) |
| Performance HUD and debug stats column | `perf_hud.gd`, `world_placement.gd` |
| Pause menu (including Save As and quit confirm) | `pause_menu.gd` |
| Mod manager | `mod_manager.gd` |
| Controls overlay | `controls_overlay.gd` |
| Advisor | `advisor_panel.gd` |
| Demand & capacity | `demand_panel.gd` |
| Budget breakdown | `budget_breakdown.gd` |
| Happiness breakdown | `happiness_breakdown_panel.gd` |
| Production and resources | `production_panel.gd` |
| Zone mix | `zone_mix_panel.gd` |
| Zone growth | `zone_growth_panel.gd` |
| Season and weather | `season_panel.gd` |
| Service staffing | `service_staffing_panel.gd` |
| City events | `events_panel.gd` |
| Events summary | `events_summary_panel.gd` |
| Construction queue | `construction_queue_panel.gd` |
| District budgets | `district_budget_panel.gd` |
| Age roadmap | `age_roadmap_panel.gd` |
| Achievements | `achievements_panel.gd` |
| Build catalog | `build_catalog.gd` |
| Data table | `data_table_panel.gd` |
| Blueprint browser | `blueprint_browser.gd` |
| Minimap and legend | `minimap.gd`, `minimap_legend.gd` |
| Campaign | `campaign_panel.gd` |
| District overview | `district_panel.gd` |
| Citizen detail | `citizen_detail.gd` |
| Chat panel | `chat_panel.gd` |
| Building detail | `building_detail.gd` |
| District policy | `district_policy_panel.gd` |
| Keybind profiles | `keybind_profiles.gd` |
| First-hour guide | `first_hour_guide.gd` |
| Loans, Locate, Maintenance, and Land value information panels | `loans_panel.gd`, `locate_panel.gd`, `maintenance_panel.gd`, `land_value_panel.gd` |
| Content mismatch | `content_mismatch_screen.gd` |
| Editor shell, toolbar, palette/recent chips, help and first-run guide, objective card, and build grid | `editor.gd`, `editor_help.gd`, `editor_onboarding.gd`, `objective_card.gd`, `editor_grid.gd` |

Panels inherit the root theme automatically when their root is a `Control`;
surfaces under a `CanvasLayer` (HUD, minimap, dashboard) are migrated in code.
The data-bound overlay surfaces (minimap, service/utility coverage, utility lines) draw from the read-only compact bounded `world_placements_compact()` bridge query capped at 4,096/8,192 placements, so readability/performance work does not scale with the full placement payload and saves/checksums stay unchanged ([[101 - Phase 8 Release Readiness]]).
The per-widget contrast rows for these surfaces live in
`godot/contrast_audit.gd` and are evaluated by
`scripts/smoke_contrast_audit.sh`.

CanvasLayer chrome follows the active theme at refresh time: the HUD helpers,
time cluster, minimap frame, minimap legend, F1 dashboard shell, and sections
index resolve the mode-aware `UiTheme` accessors and replay their semantic
roles on the next HUD refresh after a live Dark/Light/High contrast switch.
`HUD_LIGHT status=ok checks=362 hud=1 chips=1 time=1 minimap=1 toast=1
switch=1 hc=1 layout=1 contrast=1 readonly=1` (`scripts/smoke_hud_light.sh`)
pins all three modes, the re-colour on each switch, the unchanged
#1269/#1272 layout bounds, and the AA contrast rows.

Other hand-styled surfaces use the same replay contract through
`UiTheme.set_color_role()` / `set_style_role()` / `replay_roles()`: the main
menu and its Settings overlay, the Build catalog modal, the District overview,
the bottom-left Placement preview, and the "First Settlement" campaign header.
Each records its semantic role at build time and re-resolves it from the active
palette when the root theme changes, so a Dark/Light/High contrast preview
recolours the surface in place instead of keeping captured literals.
`LIGHT_MODE status=ok checks=<n> menu=1 settings=1 catalog=1 district=1
placement=1 campaign=1 switch=1 hc=1 contrast=1 restore=1`
(`scripts/smoke_light_mode.sh`) pins every surface in all three modes,
requires each fixed surface to change, checks AA contrast, and restores Dark.

The editor shell migrates the same way: its labels, toolbar buttons, palette
and recent chips, room/history panels, library popup, help and onboarding
overlays, objective card, and build-grid ruler record their semantic roles and
replay them on `theme_changed`.
`EDITOR_THEME status=ok checks=<n> light=1 hc=1 switch=1 contrast=1 restore=1`
(`scripts/smoke_editor_theme.sh`, two identical isolated runs) pins the real
editor scene in Dark, Light, and High contrast, requires every audited pair to
clear AA, requires Light to have no dark-only surface left, and restores Dark.

The three-mode theme matrix builds all 30 key surfaces once in Dark and replays
the live Settings **Theme** switch through Dark, Light, and High contrast:
main menu, Settings overlay, HUD, F1 dashboard shell and all sixteen F1
dashboard sub-panels (sections index, demand, budget breakdown, happiness
breakdown, production, zone mix, zone growth, district budgets, events
summary, construction queue, service staffing, age roadmap, season, loans,
maintenance, advisor), build catalog, district overview, pause menu, controls
help, mod manager, save picker, the Wave 106 read-only content browser, and the
multiplayer recipe / road-width / building-move debug panels. Every surface/text pair must resolve to the
active palette, differ across the three modes, and clear WCAG AA:
`THEME_MATRIX status=ok modes=3 surfaces=30 checks=212 contrast=1`
(`scripts/smoke_theme_matrix.sh`, two identical isolated runs). Under RTL
language packs the same sixteen F1 sub-panels keep their mirrored chrome,
explicit LTR numeric/data cells, and live theme role replay without losing
layout direction (`RTL_PANELS status=ok checks=4915 panels=16 ...`;
`scripts/smoke_rtl_panels.sh`, docs/16 §11c).

### 7.2.1 Icon-first compact HUD and main menu (2026-12-25)

- **Icon set:** 38 hand-authored monochrome SVG icons live under `godot/icons/` (48x48 canvas, `viewBox 0 0 24 24`, 2 px round strokes) covering menu, HUD tool, time-rate, export, detail and navigation actions. `UiTheme.icon(name)`, `set_icon_button()` and `apply_icon_button_colors()` own loading, icon sizing, tooltip and semantic tint so icons match the Dark/Light/High-contrast palette.
- **Main menu:** the primary **Continue** remains a labelled icon action; the remaining actions and profile tile use a compact three-column grid (`88x62` tiles, 24 px icon) with localized tooltip (`label + hint`), accessibility name/description, and `ui_label` metadata preserving the legacy text checksum. The column fits at 200% UI scale; `MenuScroll` remains only as a short-window fallback.
- **HUD:** the top-left panel is a compact summary card (title + population/jobs/happiness, new `base.ui.hud.compact.*` keys) with an icon-only details toggle (`base.ui.hud.details.show/hide`) that reveals the full legacy stats/instructions scroll on demand. Alerts, the road-width row and the bulldoze readout stay outside the hidden detail block. Edge-anchored 34 px icon-only rails replace the wide text action buttons: right rail for Bulldoze, Catalog, Research, Land values (+ mode), Locate and Heatmap (+ metric); bottom-left row for Bus, Bus markers, Bus edit, Stamp and Build pad. The centred time cluster uses compact icon controls for pause/play, 1x/2x/4x and vote; station chips and the minimap sit clear above the bottom row. Every icon-only control keeps a hover tooltip plus screen-reader name/description (`Design.button_label()` returns the localized label for smokes/legacy payloads).
- **First Settlement card:** narrowed to 300 px using compact panel margins, with a two-column objective grid and icon-only Copy/Export TSV actions carrying the same localized tooltips and accessibility text.
- **No stale import dependency:** `UiTheme.icon()` rasterizes the committed source SVG at runtime (2x `ImageTexture` cache owned by the `UiTheme` autoload and cleared on `_exit_tree()`, never a static Resource reference that could outlive the renderer) and only falls back to the imported texture, so newly added icons never render as blank buttons in checkouts whose `.godot/imported` cache predates them; the HUD smoke asserts every compact button icon has visible pixels. Long modal notices in the top-left card stay on one ellipsized caption line (full text retained on the label/tooltip).
- **Contract:** `HUD_LIGHT status=ok checks=362` asserts icon presence/visible pixels, non-empty tooltips, icon-only labels, details show/hide growth/restore and unchanged theme/contrast/read-only/layout bounds; the focus audit covers 48 scenes / 673 controls, and the theme matrix covers 30 surfaces (`THEME_MATRIX status=ok modes=3 surfaces=30 checks=212 contrast=1`); `MAIN_MENU` keeps `checksum=2cf1465e` and `buttons=8`; `LAYOUT_200` and `RTL_WORLD_HUD` remain green at 100/150/200% in EN/DE/pseudo/RTL.

### 7.3 Visual capture

Headless smokes prove layout, locale, and contrast, but not the rendered look.
Captures are a local verification step, not a gate. Both methods cover the same
six UI states: main menu, Settings overlay, HUD, F1 dashboard, Build catalog
modal, and District overview.

#### Manual captures

- Run the real binary on the session display, e.g.
  `DISPLAY=:0 XAUTHORITY=<session xauth> godot --path godot --script <capture.gd>`.
- The one-off harness (kept outside the repository) instantiates the real
  scene, waits for `RenderingServer.frame_post_draw`, and saves
  `get_viewport().get_texture().get_image()` as PNG at 1600x900.
- PNGs live under `/tmp/opencode/ui-shots/` and are never committed.
- This is ad hoc inspection: it has no baseline or manifest.

#### UI screenshot regression harness

`godot/visual_capture.gd` renders the same six UI states at a fixed 1920x1080 in
an offscreen `SubViewport`. Every view uses the real scene with
fixed fixtures:

- Reduced motion, English, and a fresh isolated `user://` (the script points
  `XDG_*` at a work directory), so no developer profile, save slot, or setting
  leaks into the image.
- The world scene is frozen immediately after `_ready`, so the clock stays at
  `Day 0 · 00:00`, the HUD save path is pinned, and no autosave or lifecycle
  tick runs.
- World-backed views hide the 3D branch. This is a UI baseline, not a
  GPU/terrain benchmark.

Godot's headless driver is the dummy renderer and cannot read back a viewport
texture, so captures are display-backed (X11/Xwayland, Wayland, or
`xvfb-run`); the harness says so instead of writing blank PNGs.

```bash
GODOT=/path/to/godot ./scripts/visual_regression.sh --update    # baseline + manifest
GODOT=/path/to/godot ./scripts/visual_regression.sh             # compare
GODOT=/path/to/godot ./scripts/visual_regression.sh --capture   # baseline PNGs only
GODOT=/path/to/godot ./scripts/visual_regression.sh --json
GODOT=/path/to/godot ./scripts/visual_regression.sh --ci        # advisory CI compare
./scripts/visual_regression.sh --self-test                     # no Godot, no display
```

- PNG baselines live under `/tmp/opencode/townsmith-visual/baseline`
  (`VISUAL_BASELINE_DIR` overrides) and are never committed.
- `benchmarks/visual/ui_baseline.json` is committed and stores per image
  sha256, byte size, dimensions, and mean luma. A byte-identical render passes
  on the hash alone; otherwise the PNGs are decoded and the RGB mean absolute
  difference must stay at or below 0.5% (`--threshold`).
- Compare prints one deterministic line, e.g.
  `VISUAL status=ok images=6 changed=0 max_mad=0.000 threshold=0.5` or
  `VISUAL status=error images=6 changed=2 names=build_catalog,settings
  max_mad=1.234 threshold=0.5`.
- `--self-test` covers identical images (pass), a one-level perturbation
  (pass), a threshold-exceeding perturbation (fail), a size mismatch, a
  missing render, and an unexpected render.

The committed manifest is a reference fingerprint from the capture
environment. Fonts, GPU drivers, and the Godot build can move hashes on other
hardware; local comparisons also need the local baseline PNGs, so refresh with
`--update` when the reference is intentionally re-baselined.

#### Capture matrix (manual visual review)

`scripts/visual_matrix.sh` renders the same six UI states as a full review
matrix: every theme at every UI scale, 54 PNGs at 1920x1080.

| Axis | Values |
|---|---|
| Theme | `dark`, `light`, `high_contrast` |
| UI scale | `100`, `150`, `200` percent |
| View | main menu, Settings overlay, HUD, F1 dashboard, Build catalog, District overview |

```bash
./scripts/visual_matrix.sh                       # full 3 x 3 x 6 matrix
./scripts/visual_matrix.sh --themes dark,light
./scripts/visual_matrix.sh --scales 100,200 --views hud,dashboard
./scripts/visual_matrix.sh --themes dark,light --json
./scripts/visual_matrix.sh --self-test           # fake capture, no Godot
./scripts/visual_matrix.sh --self-test --json
```

- Output: `/tmp/opencode/ui-matrix/<theme>/<scale>/<view>.png`
  (`VISUAL_MATRIX_DIR` overrides). PNGs are review artifacts and are never
  committed.
- Each successful run manages only `<out>/<theme>/<scale>/*.png`: stale matrix
  PNGs from earlier runs are removed before the current captures are published,
  other files under `<out>` are left untouched, and `images=` counts only the
  files produced by this run. Missing or unexpected matrix PNGs fail the run.
  `./scripts/visual_matrix.sh --self-test` checks this with a fake capture and
  needs neither Godot nor a display; `--self-test --json` prints one strict
  self-test object `{"status":"ok","cases":N}`.
- `--json` replaces the text markers on stdout with exactly one compact strict
  JSON object: success is
  `{"status":"ok","combos":N,"images":N,"out":"<out>"}` and a failure is
  `{"status":"error","code":"<stable code>","message":"<bounded>"}` with the
  text mode exit code (`capture_failed`, `capture_marker`, `capture_combo`,
  `missing_output`, `unexpected_output`, `out_path_symlink`, `out_dir`,
  `work_dir`, `publish_failed`, `godot_missing`, `no_display`,
  `selftest_failed`, or `invalid_arguments` for usage). `combos` counts the
  theme × scale captures and `images` the current run's published PNGs,
  matching text mode. Capture
  child output stays in the work log and never appears on stdout; key order is
  fixed, messages are bounded to 512 characters, and every numeric field is a
  validated non-negative integer serialized with NaN/Infinity rejection.
  Arguments are strict: duplicate flags, `--json=VALUE`, missing option values,
  unknown options, and stray positionals exit 2 (with a JSON error object when
  `--json` was requested); `--self-test` combines only with `--json`.
- The self-test also validates strict JSON parsing (rejecting `NaN`/`Infinity`
  constants and non-finite floats) and single-line canonical output for the
  JSON success, failure, and self-test paths.
- The three matrix themes are the three Settings **Theme** modes
  (`dark`, `light`, `high_contrast`, §7.1), each applied through
  `UiTheme.apply_mode()`. The separate `high_contrast` **color mode**
  (docs/102) is not part of this axis.
- UI scale uses the viewport's 2D size override: the UI is laid out in the same
  logical viewport as the app's `content_scale_factor` (960x540 at 200%), then
  stretched back to 1920x1080. Text is therefore upscaled rather than
  re-rasterized at the higher scale; layout, clipping, and contrast are what the
  matrix reviews.
- The harness applies the built theme through a wrapper `Control`, because a
  `SubViewport` is its own theme scope and does not inherit the window theme.
  The isolated `user://` still holds the theme/scale/reduced-motion settings the
  real scenes read on `_ready`.
- The matrix is a review aid, not a gate: there is no baseline, manifest, or
  pass/fail threshold. Use the regression harness above for change detection.
- Display-backed only, exactly like the regression harness
  (`DISPLAY`/`WAYLAND_DISPLAY` or `xvfb-run`); the headless dummy renderer
  cannot read back a viewport texture.

#### CI

`.github/workflows/ci.yml` runs the harness in the **advisory** `UI visual
regression` job when a pull request touches the Godot shell, the harness, the
manifest, or the shared Godot setup (manual dispatch always runs it). Xvfb
supplies the display and the `setup-godot` action builds the GDExtension, so the
job exercises the same path as a local run. It is deliberately **not a gate**:

- The committed manifest comes from one capture environment. CI renders with
  llvmpipe and may have different drivers or fonts, so pixels can differ for
  reasons unrelated to the change.
- `--ci` keeps the real status in the JSON summary but exits 0 on an image
  mismatch, and the job is `continue-on-error`, so a renderer failure cannot
  turn a PR red. The summary is uploaded as an artifact
  (`visual-regression-summary`); read it as "inspect the diff", not "block".
- After an intentional UI change, refresh the reference locally with
  `scripts/visual_regression.sh --update` and commit the manifest.

## 8. Audio

| Layer | Examples |
|---|---|
| **Ambience** | Wind, birds, distant traffic, river, construction |
| **City** | Crowds, shops, trains, cars, machinery |
| **Building** | Door creaks, ovens, looms, generators |
| **UI** | Clicks, placement, errors, notifications |
| **Music** | Calm, age-based layers; grows with the city |

- **Dynamic mix:** the camera altitude changes the mix (mayor view = broader city ambience; street view = detail).
- **Age-based music:** wood age = acoustic; industrial = rhythmic; modern = electronic; information = ambient.
- **No licensed music** at launch; original or licensed tracks later.
- **Accessibility:** separate music/SFX/ambience sliders; mono option; subtitles for notifications.
- **Performance:** stream long ambience; limit concurrent 3D sources; use distance attenuation.

## 9. Resource pack implications

- Textures are addressed by **material ID**, not file path.
- Resource packs can replace: material textures, prop textures/models, UI theme, icons, fonts, sounds, music.
- **No gameplay changes.** A resource pack cannot alter stats, recipes, or building rules.
- Base game must be fully playable with **flat colors** if textures fail to load.
- Provide a **template pack** with the correct folder structure and a manifest.
- Document texture size, alpha rules, mipmaps, and color space.
- Shader overrides are allowed with a compatibility warning (Q-038).

## 10. Technical constraints

- **Texture arrays**, not atlases, for materials.
- **Mipmaps + anisotropic filtering** for all voxel textures.
- **Alpha-tested** foliage; **alpha-blended** glass in a separate pass.
- **No per-voxel dynamic lights** in v1.
- **LOD/impostors** must be authored or generated consistently.
- **Memory budget:** texture arrays are the dominant VRAM cost; keep base materials at 16×16 and allow 32×32 resource packs.
- **Shader complexity:** keep the voxel shader cheap; the city has many chunks and instances.
- **Frame budget:** 100k city at 60 FPS, 1M city at ~30 FPS / 1080p on RTX 3060-class hardware. LOD, impostors, and shadow budgets are art constraints, not just engineering ones.
- **Color space:** sRGB textures; linear lighting; consistent palette across ages.

## 11. Inspirations

| Source | What to study |
|---|---|
| **Minecraft** | Palette discipline, readability, resource packs, modding |
| **Teardown** | 10 cm detail, first-person scale, lighting |
| **Cities: Skylines II** | City readability, overlays, UI density |
| **Timberborn** | Wood-era charm, modular building |
| **Anno 1800** | Age progression and city beauty |
| **Foundation** | Organic medieval growth, readable silhouettes |
| **The Sims** | Interior readability, furniture semantics |

## 12. Open art questions

- **Q-008:** Visual target and resource pack importance.
- **Q-026:** Texture resolution per voxel face.
- **Q-027:** Voxel lighting approach.
- **Q-038:** Shader support in resource packs.
- **Q-059:** Art style for citizens: stylized low-poly, voxel, or billboard?
- **Q-060:** How much visual variation between biomes/maps at launch? Current target: 3–4 biomes.
- **Q-061:** UI language: clean modern dashboard, or diegetic/newspaper style?
- **Q-065 (answered):** Living world is hybrid; art needs individual trees/animals near the camera and aggregate silhouettes at distance.
- **Q-069 (answered):** Seasons are at launch with a toggle; art needs spring/summer/autumn/winter palettes.

See [[09 - Open Questions]].
