extends RefCounted

## Slice-local world UI string table and runtime lookup.
##
## The citizen panel, the Mayor/Architect HUD, the dashboard shell plus body,
## and advisor titles are behind keys. The plan in
## `docs/16 - Localization.md` compiles content tables into this format; this
## file is the single-table slice stand-in until the shared `base.ui.*`
## pipeline lands. Citizen names stay proper nouns and never pass through here.
## Advisor details stay raw English until the bridge sends code+params.
##
## Lookup rules:
## - the locale comes from `OS.get_locale()` unless one is passed explicitly;
## - `en` and `de` are supported, everything else falls back to English;
## - a key missing from the active locale falls back to English, then `!key!`;
## - placeholders are named (`{name}`, `{id}`, ...) and substituted verbatim.
##
## Numbers are formatted here, not with `%d` / `%.0f` in UI code, so the group
## and decimal separators follow the locale (`1,234.5` in EN, `1.234,5` in DE).
## See `format_int` and `format_float`.
##
## See `docs/67 - Named Citizens.md` and `docs/69 - Localization Audit.md`.

const DEFAULT_LOCALE := "en"
const SUPPORTED_LOCALES := ["en", "de"]
## Rendered for NaN/INF; a value that cannot be read as a number renders as 0.
const NOT_AVAILABLE := "—"
const MAX_DECIMALS := 6

const TABLES := {
	"en": {
		# Citizen panel.
		"base.ui.citizen.title": "Citizens",
		"base.ui.citizen.close_hint": "F2 or Esc to close",
		"base.ui.citizen.no_selection": "No home selected.",
		"base.ui.citizen.no_selection_hint": "Right-click a completed home to inspect its residents.",
		"base.ui.citizen.selection_unavailable": "The selected placement is no longer available.",
		"base.ui.citizen.no_named": "No named residents (vacant home or not yet synced).",
		"base.ui.citizen.resident_line": "· {name}  (slot {slot}, age {age}, {employment})",
		"base.ui.citizen.employed": "employed",
		"base.ui.citizen.unemployed": "unemployed",
		"base.ui.citizen.household": "Household",
		"base.ui.citizen.household_line": "{residents} / {capacity} residents · {employed} employed",
		"base.ui.citizen.commute_income": "Commute {commute} m · income {income}/day",
		"base.ui.citizen.needs": "Food {food}% · water {water}% · rest {rest}%",
		"base.ui.citizen.household_unavailable": "Household runtime is not available yet.",

		# HUD body.
		"base.ui.hud.mayor.title": "Townsmith — Mayor Mode  (seed {seed})",
		"base.ui.hud.architect.title": "Townsmith — Architect View (read-only)  (seed {seed})",
		"base.ui.hud.blueprint": "Blueprint: {name}",
		"base.ui.hud.blueprint_mayor": "Blueprint: {name}  ·  {rooms} rooms  ·  capacity {capacity}",
		"base.ui.hud.structure": "Structure: —",
		"base.ui.hud.structure_valid": "Structure: {system}  {stories}/{max_stories} stories · span {span}/{max_span} m · foundation {foundation}/{required} m",
		"base.ui.hud.structure_invalid": "Structure: {system}  INVALID: {error} ({code})",
		"base.ui.hud.selected_none": "Selected: none",
		"base.ui.hud.selected": "Selected #{id}: {name}  ·  {rooms} rooms  ·  capacity {capacity}  ·  {jobs} jobs  ·  {footprint}",
		"base.ui.hud.valid": "VALID",
		"base.ui.hud.invalid": "INVALID: {error}",
		"base.ui.hud.target": "Target ({x}, {z})  rotation {rotation}°  {state}",
		"base.ui.hud.placements": "Placements: {placements}   Roads: {roads}   Lots: {lots}   Settlements: {settlements}   Terrain edits: {edits}",
		"base.ui.hud.city": "City: population {population} / housing {housing} ({vacant} vacant) · jobs {jobs} ({employed} employed) · happiness {happiness}",
		"base.ui.hud.needs": "Needs: {needs}",
		"base.ui.hud.treasury": "Treasury: {treasury}",
		"base.ui.hud.construction": "Construction: {active} active / {stalled} stalled   Crew: {crew}/{capacity}   Trades: {trades}   Materials: {materials} L   Save: {save}   {clock}",
		"base.ui.hud.clock_developer": "Clock: Developer",
		"base.ui.hud.clock_campaign": "Clock: Campaign · {seconds} s/day · Day {day}",

		# HUD status block.
		"base.ui.hud.age": "Age: {value}",
		"base.ui.hud.age_final": "{age} · final age",
		"base.ui.hud.age_next": "{age} · next {next} at {threshold} ({progress}%)",
		"base.ui.hud.research_line": "Research: {value}",
		"base.ui.hud.research": "{points} pts · {completed}/{total} techs · +{rate}/day",
		"base.ui.hud.tutorial_line": "Tutorial: {value}",
		"base.ui.hud.tutorial_complete": "{completed}/{total} · complete",
		"base.ui.hud.tutorial_next": "{completed}/{total} · {title}",
		"base.ui.campaign.title": "First Settlement",
		"base.ui.campaign.progress": "{completed}/{total}",
		"base.ui.campaign.complete": "Settlement founded",
		"base.ui.campaign.population": "Population {population}",
		"base.ui.campaign.next": "Next: {title}",
		"base.ui.campaign.hint": "Five steps found the settlement.",
		"base.ui.campaign.hint.lumber_camp": "Select a job building and press I to add a lumberjack.",
		"base.ui.campaign.hint.farm": "Select a job building and press I to add a farm.",
		"base.ui.campaign.hint.well": "Select a completed job building and press U to add water.",
		"base.ui.campaign.hint.house": "Place a starter home and wait for construction to finish.",
		"base.ui.campaign.hint.school": "Select a completed job building and press K to add a school.",
		"base.ui.campaign.welcome": "Founding site marked ahead. Place a starter building, then press I to add a lumberjack.",
		"base.ui.campaign.site_marker": "Founding site",
		"base.ui.campaign.a11y.name": "First Settlement objectives",
		"base.ui.campaign.a11y.founded": "Founded",
		"base.ui.campaign.a11y.not_founded": "Not founded",
		"base.ui.campaign.a11y.progress": "Step progress",
		"base.ui.campaign.a11y.done": "Done: ",
		"base.ui.campaign.a11y.next": "Next: ",
		"base.ui.campaign.a11y.pending": "Pending: ",
		"base.ui.campaign.a11y.step_hint": "Current step instruction",
		"base.ui.campaign.toast.complete": "Objective complete: {title}",
		"base.ui.campaign.toast.first_resident": "The first residents have moved in.",
		"base.ui.campaign.toast.all_complete": "Settlement founded — free play unlocked.",
		"base.ui.campaign.toast.press": "Press {key} to add: {title}",
		"base.ui.campaign.free_play_hint": "Free play: place roads, homes, and workplaces. Press F1 for the dashboard.",
		"base.ui.campaign.skip_on": "Tutorial hidden. Press Shift+K to replay it.",
		"base.ui.campaign.skip_off": "Tutorial restored at the current step.",
		"base.ui.campaign.a11y.free_play_hint": "Free play guidance. Place roads, homes, and workplaces. Press F1 for the dashboard.",
		"base.ui.pause.title": "Paused",
		"base.ui.pause.resume": "Resume",
		"base.ui.pause.save": "Save Now",
		"base.ui.pause.save_slot": "Save to slot {slot}",
		"base.ui.pause.main_menu": "Main Menu",
		"base.ui.pause.quit": "Quit",
		"base.ui.pause.restart": "Restart City",
		"base.ui.pause.restart.title": "Restart the city?",
		"base.ui.pause.restart.body": "Discard this settlement and start a new city at the founding site?",
		"base.ui.pause.restart.confirm": "Restart",
		"base.ui.pause.restart.cancel": "Cancel",
		"base.ui.pause.restart_failed": "Restart failed.",
		# Quit-to-main-menu confirmation (docs/97 Wave 78).
		"base.ui.pause.quit_confirm.title": "Leave to the main menu?",
		"base.ui.pause.quit_confirm.body": "Return to the main menu? Your last save is kept.",
		"base.ui.pause.quit_confirm.body_dirty": "Unsaved changes will be lost.",
		"base.ui.pause.quit_confirm.confirm": "Main Menu",
		"base.ui.pause.quit_confirm.cancel": "Cancel",
		"base.ui.pause.hint": "Tab/Up/Down or D-pad: focus · Left/Right: value · Enter/A: choose · Esc/B: resume",
		"base.ui.pause.saved": "Saved.",
		"base.ui.pause.saved_slot": "Saved slot {slot}",
		"base.ui.pause.save_failed": "Save failed.",
		# First-class Save As dialog (docs/97).
		"base.ui.pause.save_as": "Save As…",
		"base.ui.pause.save_as.title": "Save As",
		"base.ui.pause.save_as.hint": "Choose a slot, type a name, then Save.",
		"base.ui.pause.save_as.name": "Name",
		"base.ui.pause.save_as.name_placeholder": "Name (optional)",
		"base.ui.pause.save_as.row": "Slot {slot} · {detail}",
		"base.ui.pause.save_as.empty": "Empty",
		"base.ui.pause.save_as.unnamed": "Unnamed",
		"base.ui.pause.save_as.occupied": "Occupied",
		"base.ui.pause.save_as.meta": "Pop {population} · Day {day}",
		"base.ui.pause.save_as.save": "Save",
		"base.ui.pause.save_as.cancel": "Cancel",
		"base.ui.pause.save_as.overwrite.title": "Overwrite slot {slot}?",
		"base.ui.pause.save_as.overwrite.body": "Slot {slot} already has a save. Overwriting replaces it.",
		"base.ui.pause.save_as.overwrite.confirm": "Overwrite",
		"base.ui.pause.save_as.overwrite.cancel": "Cancel",
		"base.ui.pause.save_as.saved": "Saved slot {slot}",
		"base.ui.pause.save_as.failed": "Save failed.",
		"base.ui.pause.a11y.save_as": "Opens the Save As dialog to choose a slot and a name",
		"base.ui.pause.save_as.a11y.title": "Save As dialog",
		"base.ui.pause.save_as.a11y.hint": "Choose a slot, type a name, then save.",
		"base.ui.pause.save_as.a11y.row": "Slot {slot}: {detail}",
		"base.ui.pause.save_as.a11y.name": "Save name",
		"base.ui.pause.save_as.a11y.save": "Saves the settlement to the chosen slot",
		"base.ui.pause.save_as.a11y.cancel": "Closes Save As without writing",
		"base.ui.pause.save_as.a11y.overwrite": "Confirms overwriting the occupied slot",
		"base.ui.pause.save_as.a11y.overwrite_cancel": "Keeps the existing save in the slot",
		"base.ui.pause.save_as.a11y.overwrite_body": "Overwrite warning",
		"base.ui.pause.save_as.a11y.status": "Save As status",
		# Save indicator (docs/94 §31): transient success, sticky failure.
		"base.ui.save.saving": "Saving…",
		"base.ui.save.saved": "Saved {time} · slot {slot}",
		"base.ui.save.failed": "Save failed",
		"base.ui.save.retry": "Press R or Enter to retry.",
		"base.ui.pause.a11y.title": "Game paused",
		"base.ui.pause.a11y.resume": "Closes the pause menu and returns to the game",
		"base.ui.pause.a11y.save": "Saves the settlement immediately",
		"base.ui.pause.a11y.save_slot": "Saves the settlement to slot {slot}",
		"base.ui.pause.a11y.main_menu": "Unpauses and opens the main menu",
		"base.ui.pause.a11y.quit": "Closes the game",
		"base.ui.pause.a11y.restart": "Starts a fresh city from the founding site; unsaved changes are lost",
		"base.ui.pause.a11y.restart_confirm": "Discards the current city and starts a fresh one",
		"base.ui.pause.a11y.restart_cancel": "Keeps the current city",
		"base.ui.pause.a11y.restart_body": "Restart warning",
		"base.ui.pause.a11y.quit_confirm_body": "Main menu warning",
		"base.ui.pause.a11y.quit_confirm_confirm": "Leaves the world and opens the main menu",
		"base.ui.pause.a11y.quit_confirm_cancel": "Keeps the current world open",
		"base.ui.pause.a11y.hint": "Pause menu controls",
		"base.ui.pause.a11y.status": "Pause menu status",
		"base.ui.pause.settings": "Gameplay & audio",
		"base.ui.pause.volume": "Volume",
		"base.ui.pause.autosave": "Autosave",
		"base.ui.pause.mute": "Mute",
		"base.ui.pause.a11y.volume": "Master volume, {volume} percent",
		"base.ui.pause.a11y.autosave": "Autosave cadence: {value}",
		"base.ui.pause.a11y.mute": "Mute all game audio ({state})",
		"base.ui.pause.a11y.on": "on",
		"base.ui.pause.a11y.off": "off",
		"base.ui.pause.opened": "Paused. Resume is focused.",
		"base.ui.pause.a11y.panel": "Pause menu dialog",
		"base.ui.pause.settings_button": "Settings",
		"base.ui.pause.a11y.settings_disabled": "Full settings are in the Main Menu. Audio and autosave are adjustable in this pause menu.",
		"base.ui.pause.settings_notice": "Full settings: Main Menu. Audio and autosave are adjustable below.",
		"base.ui.pause.a11y.settings_notice": "Settings notice",
		"base.ui.pause.a11y.audio": "Gameplay and audio settings",
		"base.ui.pause.a11y.volume_label": "Master volume label",
		"base.ui.pause.a11y.autosave_label": "Autosave cadence label",
		"base.ui.pause.settings.saved": "Audio settings saved.",
		"base.ui.pause.settings.failed": "Audio settings could not be saved.",
		"base.ui.campaign.free_play": "Settlement founded — free play unlocked.",
		"base.ui.hud.commute": "Commute {commute} m · wages {wages}/day",
		"base.ui.hud.industry": "Industry: {value}",
		"base.ui.hud.industry_value": "wood {wood} · food {food} · hides {hides} · supply {supply}%",
		"base.ui.hud.utilities": "Utilities: {value}",
		"base.ui.hud.utilities_value": "water {water}% ({water_sites} sites) · power {power}% ({power_sites} sites)",
		"base.ui.hud.civic": "Civic: {value}",
		"base.ui.hud.civic_value": "school {school}% · clinic {clinic}% · fire {fire}% · police {police}% · +{research} research/day",
		"base.ui.hud.traffic": "Traffic: {value}",
		"base.ui.hud.traffic_value": "{nodes} nodes · {edges} edges · {length} m · {cars} cars",
		"base.ui.hud.treasury_value": "{balance} balance · {net}/day · tax {tax}/{business}",
		"base.ui.hud.treasury_debt": "{value} · debt {debt}",
		"base.ui.hud.treasury_bankrupt": "BANKRUPT · {value}",
		"base.ui.hud.needs_value": "food {food}% · water {water}% · rest {rest}%",
		"base.ui.hud.citizens_near": "Citizens near: {active} active · {detailed} detailed · {near} near · {far} far",
		"base.ui.heatmap.status": "District heatmap: {state} · {cells} cells · peak {peak}",
		"base.ui.heatmap.on": "on",
		"base.ui.heatmap.off": "off",
		"base.ui.heatmap.metric_line": "Metric: {metric} · peak {peak} · Shift+F7 cycles",
		"base.ui.heatmap.metric.population": "Population",
		"base.ui.heatmap.metric.jobs": "Jobs",
		"base.ui.heatmap.metric.happiness": "Happiness",
		"base.ui.heatmap.legend": "{metric} · Low → High · dark purple to bright yellow · 512 m radius · 32 m cells",
		"base.ui.heatmap.empty": "No data in range",
		"base.ui.heatmap.unavailable": "District heatmap unavailable: {code}",

		# District overview (developer panel) settlement member block.
		"base.ui.district.members.unowned": "Unowned",
		"base.ui.district.members.owner": "Owner #{id} · {role}",
		"base.ui.district.members.owner_named": "Owner {name} (#{id}) · {role}",
		"base.ui.district.members.row": "#{id} {role} · {permissions}",
		"base.ui.district.members.row_named": "{name} (#{id}) {role} · {permissions}",
		"base.ui.district.members.no_permissions": "no permissions",
		"base.ui.district.members.permission.build": "build",
		"base.ui.district.members.permission.manage": "manage",
		"base.ui.district.members.permission.tax": "tax",
		"base.ui.district.members.permission.members": "members",
		# Read-only settlement screen (docs/85 §7). Names, ids, and codes stay
		# verbatim; roles and permission tokens use localized display names.
		"base.ui.settlement_screen.title": "Settlements",
		"base.ui.settlement_screen.authority": "Authority: {mode}",
		"base.ui.settlement_screen.authority_local": "Local",
		"base.ui.settlement_screen.authority_connected": "Connected",
		"base.ui.settlement_screen.world_checksum": "World checksum: {checksum}",
		"base.ui.settlement_screen.connected_status": "Connected to {host}:{port} · player {name}",
		"base.ui.settlement_screen.page": "Page {page} of {pages} · {count} of {total}",
		"base.ui.settlement_screen.row": "{name}  ·  #{id}  ·  {owner}  ·  tax {tax}%  ·  rev {revision}  ·  {members} members",
		"base.ui.settlement_screen.owner": "{name} #{id}",
		"base.ui.settlement_screen.owner_unknown": "#{id}",
		"base.ui.settlement_screen.owner_unowned": "unowned",
		"base.ui.settlement_screen.owner_label": "Owner: {owner}",
		"base.ui.settlement_screen.person": "{name} #{id}",
		"base.ui.settlement_screen.person_unknown": "#{id}",
		"base.ui.settlement_screen.member": "{person} · {role} · {permissions}",
		"base.ui.settlement_screen.detail_title": "{name} (#{id})",
		"base.ui.settlement_screen.detail_center": "Centre ({x}, {z}) · radius {radius} m",
		"base.ui.settlement_screen.detail_tax": "Tax: {tax}%",
		"base.ui.settlement_screen.detail_revision": "Membership revision: {revision}",
		"base.ui.settlement_screen.detail_members": "Members ({count})",
		"base.ui.settlement_screen.detail_no_members": "No members.",
		"base.ui.settlement_screen.detail_empty": "Select a settlement to inspect it.",
		"base.ui.settlement_screen.footer_more": "+{count} more",
		"base.ui.settlement_screen.footer_end": "End of list",
		"base.ui.settlement_screen.footer.keyboard": "Keyboard: Tab group · ↑/↓ move · Enter accept · Esc back · PgUp/PgDn page",
		"base.ui.settlement_screen.footer.gamepad": "Gamepad: {bindings}",
		"base.ui.settlement_screen.footer.rename": "Rename: {bindings} · {save} commits · virtual keyboard opens on the field",
		"base.ui.settlement_screen.footer.rename_keyboard": "Rename: Tab moves · Enter saves · Esc cancels",
		"base.ui.settlement_screen.help": "Pages: PgUp/PgDn · Rows: ↑/↓ or 1–8 · Actions: C/N/T/Y/I/M/Del/X",
		"base.ui.settlement_screen.help_connected": "Pages: PgUp/PgDn · Rows: ↑/↓ or 1–8 · Connected: N rename · T tax",
		"base.ui.settlement_screen.empty": "No settlements in this world.",
		"base.ui.settlement_screen.unavailable": "Settlements unavailable ({code}).",
		"base.ui.settlement_screen.projection": "Projected local multiplier: x{multiplier} (preview, D-039 proposed)",
		"base.ui.settlement_screen.projection_unavailable": "Projected local multiplier: unavailable ({code})",
		"base.ui.settlement_screen.projection_connected": "Projected local multiplier: unavailable (connected mode)",
		"base.ui.settlement_screen.stale.badge": "Stale revision: {old} → {fresh}. Reload before changing.",
		"base.ui.settlement_screen.stale.retry": "Reload",
		"base.ui.settlement_screen.stale.hint": "Reload the fresh revision and clear this warning.",
		"base.ui.settlement_screen.stale.a11y": "The selected settlement changed on the server. Reload to continue.",
		"base.ui.settlement_screen.reason.stale_revision": "Reload the settlement before changing it.",
		"base.ui.settlement_screen.permissions_none": "no permissions",
		"base.ui.settlement_screen.permission.build": "build",
		"base.ui.settlement_screen.permission.manage": "manage",
		"base.ui.settlement_screen.permission.tax": "tax",
		"base.ui.settlement_screen.permission.members": "members",
		"base.ui.settlement_screen.role.owner": "owner",
		"base.ui.settlement_screen.role.manager": "manager",
		"base.ui.settlement_screen.role.builder": "builder",
		"base.ui.settlement_screen.role.member": "member",
		"base.ui.settlement_screen.action.claim": "Claim",
		"base.ui.settlement_screen.action.rename": "Rename",
		"base.ui.settlement_screen.action.tax": "Tax +5%",
		"base.ui.settlement_screen.action.transfer": "Transfer",
		"base.ui.settlement_screen.action.invite": "Invite",
		"base.ui.settlement_screen.action.cycle_role": "Cycle role",
		"base.ui.settlement_screen.action.remove_member": "Remove member",
		"base.ui.settlement_screen.action.release": "Release",
		"base.ui.settlement_screen.action.button": "{key} {action}",
		"base.ui.settlement_screen.action.button_disabled": "{key} {action} · {reason}",
		"base.ui.settlement_screen.action.result_ok": "{action} accepted (revision {revision})",
		"base.ui.settlement_screen.action.result_failed": "{action} rejected: {code} (revision {revision})",
		"base.ui.settlement_screen.action.confirm_remove": "Press Delete again to remove {person}.",
		"base.ui.settlement_screen.action.confirm_release": "Press X again to release {name} #{id}.",
		"base.ui.settlement_screen.action.cancelled": "Action cancelled.",
		"base.ui.settlement_screen.rename.title": "Rename settlement #{id}",
		"base.ui.settlement_screen.rename.count": "{count}/48 characters",
		"base.ui.settlement_screen.rename.save": "Save",
		"base.ui.settlement_screen.rename.cancel": "Cancel",
		"base.ui.settlement_screen.rename.empty": "Name must not be empty.",
		"base.ui.settlement_screen.rename.too_long": "Name must be at most 48 characters.",
		"base.ui.settlement_screen.rename.unchanged": "The name is unchanged.",
		"base.ui.settlement_screen.rename.invalid": "Name contains control characters.",
		"base.ui.settlement_screen.rename.error": "{reason} ({code})",
		"base.ui.settlement_screen.rename.rejected": "Rename failed: {reason}",
		"base.ui.settlement_screen.paging.prev": "◀ Prev",
		"base.ui.settlement_screen.paging.next": "Next ▶",
		"base.ui.settlement_screen.roster.title_invite": "Invite to {name} (#{id})",
		"base.ui.settlement_screen.roster.title_transfer": "Transfer {name} (#{id})",
		"base.ui.settlement_screen.roster.count": "{count} players · {total} registered",
		"base.ui.settlement_screen.roster.row": "{name} #{id}",
		"base.ui.settlement_screen.roster.empty": "No eligible players.",
		"base.ui.settlement_screen.roster.hint": "Keyboard: ↑/↓ move · Enter select · Esc cancel",
		"base.ui.settlement_screen.roster.hint_gamepad": "Gamepad: {bindings}",
		"base.ui.settlement_screen.roster.cancel": "Cancel",
		"base.ui.settlement_screen.a11y.title_description": "Settlement list, selected settlement detail, members, and actions.",
		"base.ui.settlement_screen.a11y.header": "Screen header",
		"base.ui.settlement_screen.a11y.header_idle": "Authority mode and world checksum.",
		"base.ui.settlement_screen.a11y.list": "Settlement list",
		"base.ui.settlement_screen.a11y.list_description": "Settlements by id. Up/down moves the selection; page up/down changes pages.",
		"base.ui.settlement_screen.a11y.list_selected": "{row} Selected settlement; up and down moves the selection.",
		"base.ui.settlement_screen.a11y.detail": "Selected settlement detail",
		"base.ui.settlement_screen.a11y.detail_empty": "No settlement is selected.",
		"base.ui.settlement_screen.a11y.member_hint": "Selects this member for role or removal actions.",
		"base.ui.settlement_screen.a11y.paging_prev": "Previous page",
		"base.ui.settlement_screen.a11y.paging_prev_hint": "Shows the previous page of settlements.",
		"base.ui.settlement_screen.a11y.paging_next": "Next page",
		"base.ui.settlement_screen.a11y.paging_next_hint": "Shows the next page of settlements.",
		"base.ui.settlement_screen.a11y.page": "Page position",
		"base.ui.settlement_screen.a11y.page_idle": "No page is loaded.",
		"base.ui.settlement_screen.a11y.action_hint": "{action} for the selected settlement.",
		"base.ui.settlement_screen.a11y.action_disabled": "{action} is unavailable: {reason}.",
		"base.ui.settlement_screen.a11y.status": "Status and errors",
		"base.ui.settlement_screen.a11y.status_idle": "No status message.",
		"base.ui.settlement_screen.a11y.footer": "Controls",
		"base.ui.settlement_screen.a11y.footer_idle": "Control hints appear here.",
		"base.ui.settlement_screen.a11y.rename.dialog": "Rename settlement",
		"base.ui.settlement_screen.a11y.rename.dialog_description": "Enter a new settlement name, then save or cancel.",
		"base.ui.settlement_screen.a11y.rename.field": "Settlement name",
		"base.ui.settlement_screen.a11y.rename.field_description": "Between 1 and 48 characters; Enter saves.",
		"base.ui.settlement_screen.a11y.rename.count": "Character count",
		"base.ui.settlement_screen.a11y.rename.count_idle": "No character count yet.",
		"base.ui.settlement_screen.a11y.rename.error": "Rename error",
		"base.ui.settlement_screen.a11y.rename.no_error": "No rename error.",
		"base.ui.settlement_screen.a11y.rename.cancel": "Cancel rename",
		"base.ui.settlement_screen.a11y.rename.cancel_hint": "Closes the dialog without saving.",
		"base.ui.settlement_screen.a11y.rename.save": "Save name",
		"base.ui.settlement_screen.a11y.rename.save_hint": "Saves the settlement name.",
		"base.ui.settlement_screen.a11y.rename.hint": "Rename controls",
		"base.ui.settlement_screen.a11y.rename.hint_idle": "Rename control hints appear here.",
		"base.ui.settlement_screen.a11y.roster.dialog": "Player roster",
		"base.ui.settlement_screen.a11y.roster.dialog_description": "Choose a player, then press Enter, or cancel.",
		"base.ui.settlement_screen.a11y.roster.list": "Eligible players",
		"base.ui.settlement_screen.a11y.roster.list_description": "Players you can choose. Up and down moves; Enter selects; Escape cancels.",
		"base.ui.settlement_screen.a11y.roster.selected": "{row} Selected player; Enter confirms.",
		"base.ui.settlement_screen.a11y.roster.count": "Roster count",
		"base.ui.settlement_screen.a11y.roster.count_idle": "No roster is open.",
		"base.ui.settlement_screen.a11y.roster.empty": "Empty roster",
		"base.ui.settlement_screen.a11y.roster.empty_idle": "Eligible players appear here.",
		"base.ui.settlement_screen.a11y.roster.hint": "Roster controls",
		"base.ui.settlement_screen.a11y.roster.hint_idle": "Roster control hints appear here.",
		"base.ui.settlement_screen.confirm.title.release": "Release settlement #{id}?",
		"base.ui.settlement_screen.confirm.title.transfer": "Transfer settlement #{id}?",
		"base.ui.settlement_screen.confirm.title.remove_member": "Remove member from #{id}?",
		"base.ui.settlement_screen.confirm.settlement": "Settlement: {name} (#{id})",
		"base.ui.settlement_screen.confirm.owner": "Owner: {owner}",
		"base.ui.settlement_screen.confirm.target": "New owner: {target}",
		"base.ui.settlement_screen.confirm.member": "Member: {target}",
		"base.ui.settlement_screen.confirm.consequence.release": "This clears the owner and every member. The site and its buildings remain.",
		"base.ui.settlement_screen.confirm.consequence.transfer": "The target becomes owner; you lose owner controls for this settlement.",
		"base.ui.settlement_screen.confirm.consequence.remove_member": "The member loses all settlement permissions immediately.",
		"base.ui.settlement_screen.confirm.cancel": "Cancel",
		"base.ui.settlement_screen.confirm.accept.release": "Release settlement",
		"base.ui.settlement_screen.confirm.accept.transfer": "Transfer ownership",
		"base.ui.settlement_screen.confirm.accept.remove_member": "Remove member",
		"base.ui.settlement_screen.confirm.hint": "Enter confirms · Esc cancels",
		"base.ui.settlement_screen.confirm.hint_gamepad": "{bindings} · Cancel is the default",
		"base.ui.settlement_screen.confirm.reconfirm": "The record changed (revision {revision}). Review it and confirm again.",
		"base.ui.settlement_screen.footer.confirm": "Confirmation open · Enter confirms · Esc cancels",
		"base.ui.settlement_screen.footer.confirm_keyboard": "Confirmation open · Enter confirms · Esc cancels",
		"base.ui.settlement_screen.a11y.confirm.dialog": "Confirm settlement action",
		"base.ui.settlement_screen.a11y.confirm.dialog_description": "Destructive settlement action. Cancel is the default choice.",
		"base.ui.settlement_screen.a11y.confirm.body": "Settlement and target",
		"base.ui.settlement_screen.a11y.confirm.body_idle": "Settlement and target details appear here.",
		"base.ui.settlement_screen.a11y.confirm.consequence": "Consequence",
		"base.ui.settlement_screen.a11y.confirm.consequence_idle": "The consequence of this action appears here.",
		"base.ui.settlement_screen.a11y.confirm.hint": "Confirmation controls",
		"base.ui.settlement_screen.a11y.confirm.hint_idle": "Confirmation control hints appear here.",
		"base.ui.settlement_screen.a11y.confirm.cancel": "Cancel",
		"base.ui.settlement_screen.a11y.confirm.cancel_hint": "Close the confirmation without changing anything.",
		"base.ui.settlement_screen.a11y.confirm.accept": "Confirm",
		"base.ui.settlement_screen.a11y.confirm.accept_hint": "Apply the selected destructive action once.",
		"base.ui.settlement_screen.a11y.roster.cancel": "Cancel roster",
		"base.ui.settlement_screen.a11y.roster.cancel_hint": "Closes the roster without choosing a player.",
		"base.ui.settlement.default_name": "Settlement {index}",
		"base.ui.settlement_screen.reason.no_core": "local core unavailable",
		"base.ui.settlement_screen.reason.no_selection": "select a settlement",
		"base.ui.settlement_screen.reason.settlement.already_owned": "already owned",
		"base.ui.settlement_screen.reason.settlement.unowned": "unowned",
		"base.ui.settlement_screen.reason.settlement.owner_required": "owner cannot be removed",
		"base.ui.settlement_screen.reason.settlement.unknown": "settlement not found",
		"base.ui.settlement_screen.reason.no_player": "no registered player",
		"base.ui.settlement_screen.reason.no_recipient": "no other registered player",
		"base.ui.settlement_screen.reason.no_invitee": "no eligible player to invite",
		"base.ui.settlement_screen.reason.no_member": "select a member",
		"base.ui.settlement_screen.reason.connected_unavailable": "connected action not available yet",
		"base.ui.hud.lifecycle": "Lifecycle: day {day} · {aged} aged · {died} died",
		"base.ui.hud.selected_owner": "  ·  owner {owner}",
		"base.ui.hud.selected_industry": "  ·  industry {kind}",
		"base.ui.hud.selected_utility": "  ·  utility {kinds}",
		"base.ui.hud.selected_service": "  ·  service {kind}",
		"base.ui.hud.selected_stories": "  ·  {system} {stories} stories",
		"base.ui.hud.selected_residents": "  ·  residents {names}",
		"base.ui.hud.wilderness": "wilderness",

		# Developer chat panel. Player names and message bodies stay raw.
		"base.ui.chat.title": "Chat (developer panel)",
		"base.ui.chat.placeholder": "Message (1–{max} characters)",
		"base.ui.chat.send": "Send",
		"base.ui.chat.help": "Enter: send · Esc: clear draft/error · Ctrl+L: focus draft",
		"base.ui.chat.empty_log": "No messages yet.",
		"base.ui.chat.char_counter": "{count}/{max} characters",
		"base.ui.chat.status_signed_in": "Signed in as {name} (#{id})",
		"base.ui.chat.status_no_identity": "No identity (set_identity)",
		"base.ui.chat.status.not_sent": "Chat message not sent.",
		"base.ui.chat.error.line": "Error: {message} ({code})",
		"base.ui.chat.error.unknown": "Unexpected chat error.",
		"base.ui.chat.error.invalid_fallback": "Invalid chat message.",
		"base.ui.chat.error.empty": "Chat message is empty.",
		"base.ui.chat.error.too_long": "Chat message is too long ({max} characters max).",
		"base.ui.chat.error.invalid": "Chat message contains a control character.",
		"base.ui.chat.error.identity": "Sign in before sending chat.",
		"base.ui.chat.error.not_ready": "Chat is not connected yet.",
		"base.ui.chat.error.malformed_sent": "chat_sent payload has a malformed entry",
		"base.ui.chat.error.malformed_log": "chat_log payload has no entries list",
		"base.ui.chat.error.malformed_entries": "chat_log payload has malformed entries",
		"base.ui.chat.panel_description": "Developer chat: transcript, draft, and send.",
		"base.ui.chat.transcript": "Chat messages",
		"base.ui.chat.transcript_description": "New messages are appended at the bottom.",
		"base.ui.chat.draft": "Message",
		"base.ui.chat.send_hint": "Send the draft message",
		"base.ui.chat.char_counter_name": "Character count",
		"base.ui.chat.unread_badge": "Unread messages",
		"base.ui.chat.unread_announcement": "{count} unread messages",
		"base.ui.chat.help_name": "Keyboard controls",
		"base.ui.chat.gamepad_help": "Gamepad controls",
		"base.ui.chat.status": "Status",
		"base.ui.chat.ignore_added": "Ignoring {name}",
		"base.ui.chat.ignore_removed": "No longer ignoring {name}",
		"base.ui.chat.ignore_list": "Ignore list ({count}): {names}",
		"base.ui.chat.ignore_unknown": "Not ignoring {name}",
		"base.ui.chat.ignore_invalid": "Enter a player name (max {max} characters).",
		"base.ui.chat.ignore_full": "Ignore list is full ({max} names).",
		"base.ui.chat.ignored_count": "Ignored: {count}",

		# Pad-only build loop and its blueprint library picker.
		"base.ui.world.build_pad": "Gamepad: D-pad / stick move · X rotate · A place · Y library · Start pause/save",
		"base.ui.world.build_pad_a11y": "Build pad",
		"base.ui.world.build_pad_desc": "Stick moves the ghost. X rotates. A places. Y opens the library. Start opens pause/save.",
		"base.ui.world.library.title": "Blueprint library",
		"base.ui.world.library.hint": "D-pad select · A load · B close",
		"base.ui.world.library.close": "Close",
		"base.ui.world.library.empty": "No blueprints in the library yet.",
		"base.ui.world.library.count": "{count} blueprint(s)",
		"base.ui.world.library.error": "Could not read the library: {code}",
		"base.ui.world.library.load_failed": "This blueprint could not be loaded.",
		# Modal messages: selection, placement, crew, save/load.
		"base.ui.modal.select_building": "Select a building first (RMB)",
		"base.ui.modal.select_building_full": "Select a building first (right-click)",
		"base.ui.modal.no_job_slots": "This building has no job slots",
		"base.ui.modal.cannot_place": "Cannot place: {error}",
		"base.ui.modal.placement_failed": "Placement failed: {error}",
		"base.ui.modal.construction_site": "Construction site created",
		"base.ui.modal.crew": "Construction crew: {count}",
		"base.ui.modal.saved": "Saved {placements} placement(s), {edits} edit(s), {sites} site(s), {roads} road(s), {lots} lot(s), {settlements} settlement(s) to {path}",
		"base.ui.modal.save_failed": "Save failed: {error}",
		"base.ui.modal.load_failed": "Load failed: {error}",
		"base.ui.modal.loaded": "Loaded {placements} placement(s) from {path}",
		"base.ui.modal.loaded_mismatch": "Loaded {placements} placement(s) but rebuilt {rebuilt}",

		# Modal messages: rare world actions. Error/content IDs and generated
		# names stay raw parameters; only the sentence is translated.
		"base.ui.modal.blueprint_failed": "Blueprint failed: {path}",
		"base.ui.modal.blueprint_rejected": "Blueprint rejected: {code}",
		"base.ui.modal.blueprint_mesh_empty": "Blueprint mesh is empty",
		"base.ui.modal.blueprint_bounds_invalid": "Blueprint bounds are invalid",
		"base.ui.modal.lot_corner_cleared": "Lot corner cleared",
		"base.ui.modal.lot_mode_help": "Lot mode: click two corners · 1/2/3 zone · Esc cancels",
		"base.ui.modal.lot_zone": "Lot zone: {zone}",
		"base.ui.modal.lot_corner": "Lot corner ({x}, {z}) · click the opposite corner",
		"base.ui.modal.lot_min_size": "Lot needs at least 4 × 4 m",
		"base.ui.modal.lot_rejected": "Lot rejected: {code}",
		"base.ui.modal.starter_catalog_failed": "Starter catalog failed: {code}",
		"base.ui.modal.starter_none": "No starter buildings at this age",
		"base.ui.modal.starter_failed": "Starter failed: {code}",
		"base.ui.modal.starter_no_path": "Starter has no package path",
		"base.ui.modal.starter_package_rejected": "Starter package rejected",
		"base.ui.modal.starter_selected": "Starter: {name} ({index}/{total})",
		"base.ui.modal.industry_removed": "Industry removed",
		"base.ui.modal.industry_failed": "Industry failed: {code}",
		"base.ui.modal.industry_selected": "Industry: {kind}",
		"base.ui.modal.service_removed": "Civic service removed",
		"base.ui.modal.service_failed": "Civic service failed: {code}",
		"base.ui.modal.service_selected": "Civic service: {kind}",
		"base.ui.modal.utility_failed": "Utility failed: {code}",
		"base.ui.modal.utility_water": "Utility: water",
		"base.ui.modal.utility_water_power": "Utility: water + power",
		"base.ui.modal.utility_removed": "Utility removed",
		"base.ui.modal.tax_failed": "Tax change failed: {code}",
		"base.ui.modal.tax_policy": "Tax policy: {name}",
		"base.ui.modal.loan_rejected": "Loan rejected: {code}",
		"base.ui.modal.loan_taken": "Borrowed {amount} · debt {debt}",
		"base.ui.modal.settlement_rejected": "Settlement rejected: {code}",
		"base.ui.modal.settlement_founded": "Founded {name}",
		"base.ui.modal.settlements_cleared": "Settlements cleared",
		"base.ui.modal.architect_view": "Read-only Architect view at the door · M returns to Mayor · voxel editing uses the workshop editor",
		"base.ui.modal.no_terrain": "No terrain at the target",
		"base.ui.modal.terrain_edit_failed": "Terrain edit failed: {code}",
		"base.ui.modal.terrain_edit": "Terrain {height} m at ({x}, {z})",
		"base.ui.modal.road_mode_help": "Road mode: click start, then end · 8 m wide · Esc cancels",
		"base.ui.modal.road_start": "Road start ({x}, {z}) · click the end",
		"base.ui.modal.road_zero_length": "Road needs a non-zero length",
		"base.ui.modal.road_added": "Road {length} m at ({x1}, {z1})..({x2}, {z2})",
		"base.ui.modal.road_rejected": "Road rejected: {code}",
		"base.ui.modal.research_none": "Research: nothing is affordable yet",
		"base.ui.modal.researched": "Researched {name}",
		"base.ui.modal.research_failed": "Research failed: {error}",

		"base.ui.help.move": "WASD pan · Q/E rotate · wheel zoom · R rotate · X raise · Z lower · N found settlement",
		"base.ui.help.edit": "LMB place · RMB select · Enter: enter selected building",
		"base.ui.help.tools": "C crew · I industry · U utility · K services · B starter · T tax · L loan · Y research · F1 dashboard · F2 citizens · {follow} · F4 materialization · F6 district focus · F7 heatmap · {clock} · V +10k · F5 save · F9 load",
		"base.ui.help.clock": "F8 clock",
		"base.ui.help.architect": "First-person view at the selected door · M / Esc returns to Mayor",

		# Controls reference (docs/94 §23). Keys mirror the world bindings.
		"base.ui.controls.title": "Controls",
		"base.ui.controls.a11y.title": "Controls reference",
		"base.ui.controls.a11y.group": "Control group",
		"base.ui.controls.a11y.keys": "Keys: {keys}",
		"base.ui.controls.a11y.hint": "Scroll with the arrow keys or Page Up and Page Down. Escape closes it.",
		"base.ui.controls.hint": "Up/Down or Page Up/Down: scroll · Esc: close",
		"base.ui.controls.group.movement": "Movement",
		"base.ui.controls.group.build": "Build",
		"base.ui.controls.group.simulation": "Simulation",
		"base.ui.controls.group.system": "System",
		"base.ui.controls.row.move": "Pan the camera · hold Shift to go faster",
		"base.ui.controls.row.rotate": "Rotate the view",
		"base.ui.controls.row.zoom": "Zoom in and out",
		"base.ui.controls.row.look": "Look around in Architect view",
		"base.ui.controls.row.select": "Select a building",
		"base.ui.controls.row.architect": "Enter the selected building (Architect view)",
		"base.ui.controls.row.back": "Back: leave a mode or panel, or open the pause menu",
		"base.ui.controls.row.road": "Road mode",
		"base.ui.controls.row.lot": "Lot mode",
		"base.ui.controls.row.rotate_blueprint": "Rotate the blueprint",
		"base.ui.controls.row.trades": "Cycle industry, utilities, and services",
		"base.ui.controls.row.zone": "Choose the lot zone",
		"base.ui.controls.row.dashboard": "City dashboard",
		"base.ui.controls.row.citizens": "Citizens panel",
		"base.ui.controls.row.views": "Follow, district focus, heatmap, construction clock",
		"base.ui.controls.row.found": "Found a settlement",
		"base.ui.controls.row.save": "Save and load",
		"base.ui.controls.row.settlements": "Settlement screen",
		"base.ui.controls.row.help": "Open this controls reference",
		"base.ui.controls.row.mayor": "Back to Mayor view",

		# Dashboard shell.
		"base.ui.dashboard.title": "City Dashboard",
		"base.ui.dashboard.close_hint": "F1 or Esc to close",
		"base.ui.dashboard.policy_hint": "P create · Shift+P remove · J construction · [ ] tax · , . funding",
		"base.ui.dashboard.section.population": "Population",
		"base.ui.dashboard.section.district": "District",
		"base.ui.dashboard.section.settlements": "Settlements",
		"base.ui.dashboard.section.age": "Age",
		"base.ui.dashboard.section.research": "Research",
		"base.ui.dashboard.section.tutorial": "Tutorial",
		"base.ui.dashboard.section.work": "Work",
		"base.ui.dashboard.section.wellbeing": "Wellbeing",
		"base.ui.dashboard.section.utilities": "Utilities",
		"base.ui.dashboard.section.civic": "Civic services",
		"base.ui.dashboard.section.treasury": "Treasury",
		"base.ui.dashboard.section.industry": "Industry",
		"base.ui.dashboard.section.roads": "Roads",
		"base.ui.dashboard.section.construction": "Construction",
		"base.ui.dashboard.section.policies": "Policies",
		"base.ui.dashboard.section.advisor": "Advisor",

		# Demand and capacity section.
		"base.ui.demand.title": "Demand & capacity",
		"base.ui.demand.row.housing": "Housing",
		"base.ui.demand.row.jobs": "Jobs",
		"base.ui.demand.row.utilities": "Utilities",
		"base.ui.demand.status.short": "Short",
		"base.ui.demand.status.balanced": "Balanced",
		"base.ui.demand.status.over": "Over capacity",
		"base.ui.demand.housing.line": "{demand} residents / {capacity} homes · {gap}",
		"base.ui.demand.housing.short": "{gap} short",
		"base.ui.demand.housing.none_vacant": "no vacancy",
		"base.ui.demand.housing.vacant": "{gap} vacant",
		"base.ui.demand.jobs.line": "{filled} filled / {capacity} jobs · {vacant} vacant · {unemployed} unemployed",
		"base.ui.demand.utilities.line": "{segments}",
		"base.ui.demand.unit_short.housing": "residents vs homes",
		"base.ui.demand.unit_short.jobs": "workers vs jobs",
		"base.ui.demand.unit_short.utilities": "demand vs capacity",
		"base.ui.demand.utilities.water": "Water {demand} / {capacity} · {headroom} · {served}% served",
		"base.ui.demand.utilities.power": "Power {demand} / {capacity} · {headroom} · {served}% served",
		"base.ui.demand.headroom.spare": "{value} headroom",
		"base.ui.demand.headroom.short": "{value} short",
		"base.ui.demand.a11y.name": "Demand and capacity",
		"base.ui.demand.a11y.housing": "Housing demand",
		"base.ui.demand.a11y.jobs": "Jobs demand",
		"base.ui.demand.a11y.utilities": "Utility capacity",
		"base.ui.demand.a11y.row_name": "{label}: {status}",
		"base.ui.demand.a11y.row": "{label}: {status}. {unit} {detail}",
		"base.ui.demand.a11y.row_unavailable": "{label}: not available. {unit}",
		"base.ui.demand.unit.housing": "Unit: residents needing a home versus completed housing slots.",
		"base.ui.demand.unit.jobs": "Unit: workers seeking work versus completed job slots.",
		"base.ui.demand.unit.utilities": "Unit: demand units versus installed site capacity; headroom is capacity minus demand.",

		# Dashboard body.
		"base.ui.dashboard.body.population": "{residents} residents · {occupied} / {housing} housing · {vacant} vacant",
		"base.ui.dashboard.body.district": "{residents} residents · {housing} housing ({vacant} vacant)",
		"base.ui.dashboard.body.district_jobs": "{jobs} jobs · {employed} employed",
		"base.ui.dashboard.body.district_needs": "happiness {happiness} · {needs} · commute {commute} m",
		"base.ui.dashboard.body.district_hint": "Within {radius} m of the camera target · completed buildings only",
		"base.ui.dashboard.body.district_focus": "District focus: selected building",
		"base.ui.dashboard.body.district_focus_hint": "Within {radius} m of the selected building · completed buildings only",
		"base.ui.dashboard.body.district_focus_action_selection": "F6: focus the selected building",
		"base.ui.dashboard.body.district_focus_action_camera": "F6: back to camera focus",
		"base.ui.dashboard.body.district_unavailable": "District data unavailable.",
		"base.ui.dashboard.body.settlements_count": "{count} founded · selected: {selected}",
		"base.ui.dashboard.body.settlements_none": "No settlements founded.",
		"base.ui.dashboard.body.settlements_unavailable": "Settlement data unavailable.",
		"base.ui.dashboard.body.settlement_none": "none",
		"base.ui.dashboard.body.settlement_row": "{id}. {name} · {owner} · centre {x}, {z} · radius {radius} m",
		"base.ui.dashboard.body.settlement_row_selected": "▸ {id}. {name} · {owner} · centre {x}, {z} · radius {radius} m · selected",
		"base.ui.dashboard.body.settlement_focus": "Settlement focus: {name}",
		"base.ui.dashboard.body.settlement_focus_hint": "Within {radius} m of the settlement centre · completed buildings only",
		"base.ui.dashboard.body.settlement_hint": "PageUp / PageDown: cycle settlements, including none",
		"base.ui.dashboard.body.settlement_detail_title": "Settlement detail",
		"base.ui.dashboard.body.settlement_detail": "{name} · owner {owner} · id {id} · centre {x}, {z} · radius {radius} m",
		"base.ui.dashboard.body.settlement_detail_district": "Within {radius} m · {residents} residents · {housing} housing ({vacant} vacant)",
		"base.ui.dashboard.body.settlement_detail_jobs": "{jobs} jobs · {employed} employed · {unemployed} unemployed",
		"base.ui.dashboard.body.settlement_detail_buildings": "completed buildings {completed} · construction sites {sites}",
		"base.ui.dashboard.body.settlement_detail_policy": "Policy at the centre: {name} · tax ×{tax} · funding {funding}",
		"base.ui.dashboard.body.settlement_detail_policy_none": "No containing policy at the settlement centre.",
		"base.ui.dashboard.body.settlement_members_more": "+{count} more members",
		"base.ui.dashboard.body.policies_count": "Policies registered: {count}",
		"base.ui.dashboard.body.policy": "{name} · tax ×{tax} · funding {funding}",
		"base.ui.dashboard.body.policy_construction_allowed": "construction allowed",
		"base.ui.dashboard.body.policy_construction_blocked": "construction blocked",
		"base.ui.dashboard.body.policy_allowlist": "allowlist: {count}",
		"base.ui.dashboard.body.policy_none": "No policy covers this point.",
		"base.ui.dashboard.body.policies_unavailable": "Policy data unavailable.",
		"base.ui.dashboard.body.citizens_near": "Citizens near: {active} active · {detailed} detailed",
		"base.ui.dashboard.body.age_final": "{age} · final age",
		"base.ui.dashboard.body.age_next": "{age} · next {next} at {threshold} ({progress}%)",
		"base.ui.dashboard.body.research": "{points} points · +{rate}/day · {completed} / {total} technologies",
		"base.ui.dashboard.body.tutorial_complete": "{completed} / {total} complete",
		"base.ui.dashboard.body.tutorial_next": "{completed} / {total} · next: {title}",
		"base.ui.dashboard.body.work": "{filled} / {jobs} jobs filled · {unemployed} unemployed · commute {commute} m",
		"base.ui.dashboard.body.happiness": "happiness {value}",
		"base.ui.dashboard.body.needs": "needs {needs}",
		"base.ui.dashboard.body.needs_values": "food {food}% · water {water}% · rest {rest}%",
		"base.ui.dashboard.body.utilities_closed": "food — · water — · power —",
		"base.ui.dashboard.body.utilities": "food {food}% · water {water}% · power {power}%",
		"base.ui.dashboard.body.civic_closed": "school — · clinic — · fire — · police —",
		"base.ui.dashboard.body.civic": "school {school}% · clinic {clinic}% · fire {fire}% · police {police}% · +{research} research/day",
		"base.ui.dashboard.body.treasury_closed": "closed",
		"base.ui.dashboard.body.treasury": "{balance} balance · {net}/day · debt {debt}",
		"base.ui.dashboard.body.treasury_bankrupt": "BANKRUPT · {treasury}",
		"base.ui.dashboard.body.industry": "wood {wood} · food {food} · hides {hides}",
		"base.ui.dashboard.body.roads_closed": "no road store",
		"base.ui.dashboard.body.roads": "{nodes} nodes · {edges} edges · {length} m · {components} components",
		"base.ui.dashboard.body.construction": "{active} active · {stalled} stalled · {completed} completed",
		"base.ui.dashboard.body.no_advice": "No advice available.",
		"base.ui.dashboard.body.advisor_fallback": "Advisor",

		# Settlement tax control (Shift+T). Only the sentence is translated;
		# bridge error codes, ids, and checksums stay verbatim parameters.
		"base.ui.dashboard.settlement_tax.projection": "Projected local multiplier: x{multiplier} (preview, D-039 proposed)",
		"base.ui.dashboard.settlement_tax.success": "Settlement tax: {rate}% · checksum {checksum}",
		"base.ui.dashboard.settlement_tax.unowned": "settlement.unowned",
		"base.ui.dashboard.settlement_tax.failed": "{code}: {message}",

		# Settlement claim control (Shift+C). Only the sentence is translated;
		# bridge error codes, ids, player ids, and checksums stay verbatim.
		"base.ui.dashboard.settlement_claim.success": "Claimed settlement #{id} as player #{player} · checksum {checksum}",
		"base.ui.dashboard.settlement_claim.already_owned": "Settlement #{id} is already owned by player #{player}",
		"base.ui.dashboard.settlement_claim.failed": "{code}: {message}",
		"base.ui.dashboard.settlement_claim.register_failed": "Player registration failed: {code}: {message}",

		# Settlement transfer control (Shift+Y). Only the sentence is
		# translated; bridge error codes, ids, player ids, and revisions stay
		# verbatim parameters.
		"base.ui.dashboard.settlement_transfer.success": "Transferred settlement #{id}: player #{from} → player #{to} · revision {revision}",
		"base.ui.dashboard.settlement_transfer.failed": "{code}: {message}",
		"base.ui.dashboard.settlement_transfer.unowned": "Settlement #{id} is unowned; claim it before transferring",
		"base.ui.dashboard.settlement_transfer.no_recipient": "No local transfer recipient for settlement #{id}",

		# Settlement release control (Shift+X, two presses). Only the
		# sentence is translated; bridge codes/ids/revisions stay parameters.
		"base.ui.dashboard.settlement_release.armed": "Press Shift+X again to release #{id}",
		"base.ui.dashboard.settlement_release.success": "Released settlement #{id} · revision {revision}",
		"base.ui.dashboard.settlement_release.unowned": "Settlement #{id} is unowned; nothing to release",
		"base.ui.dashboard.settlement_release.unavailable": "Settlement #{id} is no longer available",
		"base.ui.dashboard.settlement_release.failed": "{code}: {message}",

		# Settlement rename overlay (Shift+R). Only the sentences are
		# translated; codes, names, ids, revisions, and checksums stay verbatim.
		"base.ui.dashboard.settlement_rename.title": "Rename {name}",
		"base.ui.dashboard.settlement_rename.hint": "Enter renames · Esc cancels",
		"base.ui.dashboard.settlement_rename.empty": "A settlement name cannot be empty.",
		"base.ui.dashboard.settlement_rename.unchanged": "That is already the settlement name.",
		"base.ui.dashboard.settlement_rename.success": "Renamed settlement #{id} · revision {revision} · checksum {checksum}",
		"base.ui.dashboard.settlement_rename.rejected": "{code}: {message}",

		# Settlement membership block and controls (Shift+I/Shift+M/Shift+Delete).
		# Role names and permission tokens are localized; ids, codes, and
		# revisions stay verbatim parameters.
		"base.ui.dashboard.settlement_members.unowned": "Members — · revision {revision}",
		"base.ui.dashboard.settlement_members.unowned_action": "Settlement #{id} is unowned; claim it before managing members",
		"base.ui.dashboard.settlement_members.summary": "Owner #{owner} · {count} members · revision {revision} · tax {tax}%",
		"base.ui.dashboard.settlement_members.summary_named": "Owner #{owner} {name} · {count} members · revision {revision} · tax {tax}%",
		"base.ui.dashboard.settlement_members.empty": "No members yet.",
		"base.ui.dashboard.settlement_members.row": "#{id} {role} · {permissions}",
		"base.ui.dashboard.settlement_members.row_named": "#{id} {name} · {role} · {permissions}",
		"base.ui.dashboard.settlement_members.no_permissions": "no permissions",
		"base.ui.dashboard.settlement_members.permission.build": "build",
		"base.ui.dashboard.settlement_members.permission.manage": "manage",
		"base.ui.dashboard.settlement_members.permission.tax": "tax",
		"base.ui.dashboard.settlement_members.permission.members": "members",
		"base.ui.dashboard.settlement_members.hint_invite": "Shift+I: invite the next local player as member",
		"base.ui.dashboard.settlement_members.hint_role": "Shift+M: cycle the lowest member's role",
		"base.ui.dashboard.settlement_members.hint_remove": "Shift+Delete twice: remove the lowest member",
		"base.ui.dashboard.settlement_members.no_eligible": "No unlisted local player is available to invite.",
		"base.ui.dashboard.settlement_members.no_member": "Settlement #{id} has no non-owner member to change.",
		"base.ui.dashboard.settlement_members.remove_armed": "Press Shift+Delete again to remove player #{player}",
		"base.ui.dashboard.settlement_members.remove_armed_named": "Press Shift+Delete again to remove player #{player} {name}",
		"base.ui.dashboard.settlement_members.invite_success": "Invited player #{player} as {role} · revision {revision}",
		"base.ui.dashboard.settlement_members.invite_success_named": "Invited player #{player} {name} as {role} · revision {revision}",
		"base.ui.dashboard.settlement_members.role_success": "Player #{player} is now {role} · revision {revision}",
		"base.ui.dashboard.settlement_members.role_success_named": "Player #{player} {name} is now {role} · revision {revision}",
		"base.ui.dashboard.settlement_members.remove_success": "Removed player #{player} · revision {revision}",
		"base.ui.dashboard.settlement_members.remove_success_named": "Removed player #{player} {name} · revision {revision}",
		"base.ui.dashboard.settlement_members.failed": "{code}: {message}",
		"base.ui.dashboard.settlement_members.register_failed": "Player registration failed: {code}: {message}",

		# Compact dashboard policy editing. Bridge error codes, ids, and
		# policy names stay verbatim parameters.
		"base.ui.policies.created": "Policy {id} created: {name}",
		"base.ui.policies.updated": "Policy {id} updated",
		"base.ui.policies.removed": "Policy {id} removed",
		"base.ui.policies.no_target": "No policy covers the district centre. P creates one.",
		"base.ui.policies.failed": "Policy change failed: {code}",

		# Advisor titles, keyed by the stable code from `core_city::advisor`.
		# One title per code; the Rust detail stays English until the protocol
		# carries code+params. Unknown codes fall back to the bridge title.
		"base.advisor.city.bankrupt.title": "Treasury bankrupt",
		"base.advisor.city.food_shortage.title": "Food shortage",
		"base.advisor.city.water_shortage.title": "Water shortage",
		"base.advisor.city.power_shortage.title": "Power shortage",
		"base.advisor.city.school_shortage.title": "School shortage",
		"base.advisor.city.clinic_shortage.title": "Clinic shortage",
		"base.advisor.city.fire_shortage.title": "Fire coverage is low",
		"base.advisor.city.police_shortage.title": "Police coverage is low",
		"base.advisor.city.unemployment.title": "Residents are unemployed",
		"base.advisor.city.vacant_homes.title": "Homes are standing empty",
		"base.advisor.city.unhappy.title": "Residents are unhappy",
		"base.advisor.city.long_commutes.title": "Commutes are long",
		"base.advisor.city.no_residents.title": "No residents yet",
		"base.advisor.city.budget_deficit.title": "The city is running a deficit",
		"base.advisor.city.debt.title": "Outstanding loans",
		"base.advisor.city.traffic_disconnected.title": "Road network is disconnected",
		"base.advisor.city.no_roads.title": "No roads",
		"base.advisor.city.construction_stalled.title": "Construction is stalled",
		"base.advisor.city.construction_active.title": "Construction is in progress",
		"base.advisor.city.healthy.title": "The city is healthy",
		"base.advisor.city.services_healthy.title": "Services are healthy",
		"base.advisor.city.quiet.title": "No urgent issues",

		"base.advisor.city.bankrupt.detail": "Placement and borrowing are blocked. Raise taxes or repay debt before building.",
		"base.advisor.city.budget_deficit.detail": "The city is losing {net} per day.",
		"base.advisor.city.clinic_shortage.detail": "Clinic coverage is {supply}.",
		"base.advisor.city.construction_active.detail": "{active} construction sites are active.",
		"base.advisor.city.construction_stalled.detail": "{stalled} construction sites are stalled.",
		"base.advisor.city.debt.detail": "Outstanding debt is {debt}.",
		"base.advisor.city.fire_shortage.detail": "Fire coverage is {supply}.",
		"base.advisor.city.food_shortage.detail": "Food supply is {supply}.",
		"base.advisor.city.healthy.detail": "Needs, services, employment, and cash flow are all in good shape.",
		"base.advisor.city.long_commutes.detail": "Average commute is {commute} m.",
		"base.advisor.city.no_residents.detail": "{housing} housing units are vacant.",
		"base.advisor.city.no_roads.detail": "{population} residents commute without a road network.",
		"base.advisor.city.police_shortage.detail": "Police coverage is {supply}.",
		"base.advisor.city.power_shortage.detail": "Power supply is {supply}.",
		"base.advisor.city.quiet.detail": "Place a blueprint or let the simulation run to generate advice.",
		"base.advisor.city.school_shortage.detail": "School coverage is {supply}.",
		"base.advisor.city.services_healthy.detail": "Food, water, power, and civic services are meeting demand.",
		"base.advisor.city.traffic_disconnected.detail": "The road network has {components} components.",
		"base.advisor.city.unemployment.detail": "{unemployed} residents are unemployed; employment is {employment}.",
		"base.advisor.city.unhappy.detail": "Happiness is {happiness}.",
		"base.advisor.city.vacant_homes.detail": "{vacancies} of {housing} homes are vacant.",
		"base.advisor.city.water_shortage.detail": "Water supply is {supply}.",


		# Follow camera.
		"base.ui.citizen.follow_hint": "F3 follows the selected home · Esc stops",
		"base.ui.citizen.following": "Following home #{id} · Esc stops",
		"base.ui.citizen.follow_started": "Following home #{id} · F3 or Esc stops",
		"base.ui.citizen.follow_stopped": "Follow stopped",
		"base.ui.citizen.follow_select_first": "Select a completed home first (RMB)",
		"base.ui.help.follow": "F3 follow home",

		# Standalone settlement ownership editor (developer scene). Settlement
		# names, ids, role strings, and bridge error codes stay verbatim.
		"base.ui.settlement_editor.title": "Settlement ownership editor",
		"base.ui.settlement_editor.subtitle": "Developer bridge tool (docs/48 §2.2). In-memory only.",
		"base.ui.settlement_editor.seed": "Seed {seed}",
		"base.ui.settlement_editor.button.fixture": "Fixture",
		"base.ui.settlement_editor.button.refresh": "Refresh",
		"base.ui.settlement_editor.button.new_session": "New session (N)",
		"base.ui.settlement_editor.state": "Seed {seed} · {count} settlements · checksum {checksum}",
		"base.ui.settlement_editor.selected_record": "Selected record",
		"base.ui.settlement_editor.no_selection": "No settlement selected",
		"base.ui.settlement_editor.detail_empty": "No settlement selected.\nPick a row to inspect it.",
		"base.ui.settlement_editor.form.selected": "Selected #{id}",
		"base.ui.settlement_editor.label.name": "Name",
		"base.ui.settlement_editor.label.center_x": "Centre X",
		"base.ui.settlement_editor.label.center_z": "Centre Z",
		"base.ui.settlement_editor.label.radius_m": "Radius m",
		"base.ui.settlement_editor.label.player_id": "Player id",
		"base.ui.settlement_editor.label.role": "Role",
		"base.ui.settlement_editor.label.tax_percent": "Tax %",
		"base.ui.settlement_editor.action.found": "Found",
		"base.ui.settlement_editor.action.claim": "Claim",
		"base.ui.settlement_editor.action.rename": "Rename",
		"base.ui.settlement_editor.action.transfer": "Transfer",
		"base.ui.settlement_editor.action.invite": "Invite",
		"base.ui.settlement_editor.action.set_role": "Set role",
		"base.ui.settlement_editor.action.remove_member": "Remove member",
		"base.ui.settlement_editor.action.set_tax": "Set tax",
		"base.ui.settlement_editor.action.list": "List",
		"base.ui.settlement_editor.note": "Claim needs an explicit player id. Other actions use the current owner.",
		"base.ui.settlement_editor.ready": "Ready.",
		"base.ui.settlement_editor.help": "1–9 pick · F found · C claim · R name · T move\nI invite · P role · X drop · M tax · N reset",
		"base.ui.settlement_editor.footer": "Local bridge only · never contacts a server · errors never abort the tool.",
		"base.ui.settlement_editor.message.new_session": "New empty settlement session for seed {seed}.",
		"base.ui.settlement_editor.message.refreshed": "List refreshed.",
		"base.ui.settlement_editor.message.ok": "{context}: ok",
		"base.ui.settlement_editor.message.failed": "{context} failed: {code} ({message})",
		"base.ui.settlement_editor.message.no_core": "{context} failed: no_core (bridge not loaded)",
		"base.ui.settlement_editor.message.missing": "{context} failed: settlement.unknown (no record #{id})",
		"base.ui.settlement_editor.message.no_selection": "{context} failed: no_selection (select a settlement first)",
		"base.ui.settlement_editor.row": "#{id}  {name}  ·  {owner}  ·  rev {revision}  ·  tax {tax}%  ·  members {members}",
		"base.ui.settlement_editor.detail.identity": "id {id} · owned {owned} · owner id {owner} · owner label {label}",
		"base.ui.settlement_editor.detail.center": "center {center} · radius {radius} m · tax {tax}%",
		"base.ui.settlement_editor.detail.revision": "membership revision {revision} · checksum {checksum}",
		"base.ui.settlement_editor.detail.members": "members: {members}",
		"base.ui.settlement_editor.owner.unowned": "unowned",
		"base.ui.settlement_editor.members.none": "none",
		"base.ui.settlement_editor.owned.yes": "yes",
		"base.ui.settlement_editor.owned.no": "no",
		"base.ui.settlement_editor.a11y.title_description": "Local bridge editor for settlement ownership and membership. In-memory only.",
		"base.ui.settlement_editor.a11y.subtitle": "Developer bridge tool, in-memory only.",
		"base.ui.settlement_editor.a11y.list": "Settlement list",
		"base.ui.settlement_editor.a11y.list_description": "No settlement selected.",
		"base.ui.settlement_editor.a11y.list_selected": "Selected {row}",
		"base.ui.settlement_editor.a11y.detail_title": "Selected settlement",
		"base.ui.settlement_editor.a11y.detail": "Settlement detail and membership revision",
		"base.ui.settlement_editor.a11y.detail_empty": "No settlement selected. Pick a row to inspect it.",
		"base.ui.settlement_editor.a11y.state": "Editor state",
		"base.ui.settlement_editor.a11y.roster": "Registered players",
		"base.ui.settlement_editor.a11y.roster_empty": "No players registered.",
		"base.ui.settlement_editor.a11y.target": "Pending invite and transfer target",
		"base.ui.settlement_editor.a11y.page": "Settlement pages",
		"base.ui.settlement_editor.a11y.page_idle": "One page.",
		"base.ui.settlement_editor.a11y.paging_prev": "Previous page",
		"base.ui.settlement_editor.a11y.paging_prev_hint": "Show the previous page of settlements.",
		"base.ui.settlement_editor.a11y.paging_next": "Next page",
		"base.ui.settlement_editor.a11y.paging_next_hint": "Show the next page of settlements.",
		"base.ui.settlement_editor.a11y.form_title": "Settlement form",
		"base.ui.settlement_editor.a11y.form_description": "Edit the selected settlement or create a new one.",
		"base.ui.settlement_editor.a11y.field_name": "Settlement name",
		"base.ui.settlement_editor.a11y.field_center_x": "Centre X coordinate",
		"base.ui.settlement_editor.a11y.field_center_z": "Centre Z coordinate",
		"base.ui.settlement_editor.a11y.field_radius": "Settlement radius in metres",
		"base.ui.settlement_editor.a11y.field_player": "Player id",
		"base.ui.settlement_editor.a11y.field_role": "Member role",
		"base.ui.settlement_editor.a11y.field_tax": "Tax rate percent",
		"base.ui.settlement_editor.a11y.field_hint": "Form field for bridge mutations.",
		"base.ui.settlement_editor.a11y.action_hint": "{action} applies to the selected settlement.",
		"base.ui.settlement_editor.a11y.message": "Editor messages and errors",
		"base.ui.settlement_editor.a11y.message_idle": "No message.",
		"base.ui.settlement_editor.a11y.help": "Keyboard help",
		"base.ui.settlement_editor.a11y.device": "Input help",
		"base.ui.settlement_editor.a11y.footer": "Editor footer",
		"base.ui.settlement_editor.a11y.release_title": "Release settlement",
		"base.ui.settlement_editor.a11y.release_body": "Release confirmation for settlement #{id}.",
		"base.ui.settlement_editor.a11y.release_error": "Release error",
		"base.ui.settlement_editor.a11y.release_no_error": "No release error.",
		"base.ui.settlement_editor.a11y.release_cancel_hint": "Close the dialog without releasing.",
		"base.ui.settlement_editor.a11y.release_confirm_hint": "Clear the owner and every member.",
		"base.ui.settlement_editor.a11y.release_hint": "Choose Cancel or Release.",
		"base.ui.settlement_editor.button.prev_page": "Previous page",
		"base.ui.settlement_editor.button.next_page": "Next page",
		"base.ui.settlement_editor.button.release": "Release",
		"base.ui.settlement_editor.button.register_player": "Register player",
		"base.ui.settlement_editor.button.next_target": "Next target",
		"base.ui.settlement_editor.release.title": "Release settlement #{id}",
		"base.ui.settlement_editor.release.body": "This clears the owner and every member. Release cannot be undone.",
		"base.ui.settlement_editor.release.cancel": "Cancel",
		"base.ui.settlement_editor.release.failed": "Release failed: {code} ({message})",
		"base.ui.settlement_editor.release.canceled": "Release cancelled.",
		"base.ui.settlement_editor.gamepad.keyboard": "Keyboard: arrows move · Enter accept · Esc cancel · PageUp/PageDown page",
		"base.ui.settlement_editor.gamepad.pad": "Gamepad: D-pad/stick move · A accept · B cancel",

		# Front-end shell (docs/86). The menu only names destinations; hints stay
		# short and say when a destination is a developer scene or needs a server.
		"base.ui.menu.title": "Townsmith",
		"base.ui.menu.subtitle": "Voxel city builder · pre-production shell",
		"base.ui.menu.new_city": "New City",
		"base.ui.menu.blueprints": "Blueprints",
		"base.ui.menu.resume": "Resume City",
		"base.ui.menu.recover": "Restore Backup",
		"base.ui.menu.hint.recover": "Recover slot {slot} from the {date} backup.",
		"base.ui.menu.recover.title": "Restore backup?",
		"base.ui.menu.recover.body": "Replace the unreadable save in slot {slot} with the {date} backup?",
		"base.ui.menu.recover.confirm": "Restore",
		"base.ui.menu.recover.cancel": "Cancel",
		"base.ui.menu.blueprint_editor": "Blueprint Editor",
		"base.ui.menu.terrain_preview": "Terrain Preview",
		"base.ui.menu.multiplayer": "Multiplayer",
		"base.ui.menu.settings": "Settings",
		"base.ui.menu.quit": "Quit",
		"base.ui.menu.hint.new_city": "World placement preview: streamed terrain, ghost, placement.",
		"base.ui.menu.hint.blueprints": "Browse saved blueprint packages and their thumbnails.",
		"base.ui.menu.hint.resume": "Continue the saved settlement.",
		"base.ui.menu.hint.resume_saved": "Continue from {date}",
		"base.ui.menu.save_corrupt": "The save could not be read. Start a new city or repair the save file.",
		"base.ui.menu.slots.title": "Choose a save",
		"base.ui.menu.slots.hint": "Pick a slot to continue. Empty or corrupt slots cannot be loaded.",
		"base.ui.menu.slots.sort": "Sort",
		"base.ui.menu.slots.sort.name": "Name",
		"base.ui.menu.slots.sort.population": "Population",
		"base.ui.menu.slots.sort.age": "Age",
		"base.ui.menu.slots.a11y.sort": "Sort saves",
		"base.ui.menu.slots.a11y.sort_hint": "Order the save list by name, population, or age.",
		"base.ui.menu.slots.cancel": "Cancel",
		"base.ui.menu.slots.empty": "Empty",
		"base.ui.menu.slots.thumb_a11y": "Saved view preview",
		"base.ui.menu.slots.corrupt": "Corrupt save",
		"base.ui.menu.slots.row": "Slot {slot} — {detail}",
		"base.ui.menu.slots.meta": "Pop {population} · Day {day}",
		"base.ui.menu.slots.continue_named": "Continue \"{name}\" — {date}",
		"base.ui.menu.slots.continue_unnamed": "Continue — {date}",
		"base.ui.menu.slots.continue_multi": "Continue — {count} saves, newest {date}",
		"base.ui.menu.slots.summary": "Slots: {used}/{total} · newest {detail}",
		"base.ui.menu.slots.a11y.summary": "Saved slots: {used} of {total}, newest {detail}",
		"base.ui.menu.slots.rename": "Rename",
		"base.ui.menu.slots.delete": "Delete",
		"base.ui.menu.slots.duplicate": "Duplicate",
		"base.ui.menu.slots.repair": "Repair previews",
		"base.ui.menu.slots.repair_result": "Repaired {count} previews",
		"base.ui.menu.slots.repair_result_corrupt": "Repaired {count} previews · replaced {corrupt} corrupt",
		"base.ui.menu.slots.repair_clean": "Previews are up to date",
		"base.ui.menu.slots.copy_suffix": " (copy)",
		"base.ui.menu.slots.copy_status": "Copied slot {source} to slot {target}.",
		"base.ui.menu.slots.copy_full": "No free slot to duplicate into.",
		"base.ui.menu.slots.copy_failed": "Could not duplicate that save.",
		"base.ui.menu.slots.confirm": "Delete slot {slot}?",
		"base.ui.menu.slots.confirm_delete": "Delete",
		"base.ui.menu.slots.confirm_cancel": "Cancel",
		"base.ui.menu.slots.rename_hint": "Save name (max 24); Enter saves, Esc cancels",
		"base.ui.menu.slots.a11y.row": "Load slot {slot}",
		"base.ui.menu.slots.a11y.rename": "Rename slot {slot}",
		"base.ui.menu.slots.a11y.delete": "Delete slot {slot}",
		"base.ui.menu.slots.a11y.duplicate": "Duplicate the selected save",
		"base.ui.menu.slots.a11y.duplicate_hint": "Copies a readable save into the first free slot; the original is unchanged",
		"base.ui.menu.slots.a11y.repair": "Repair save previews",
		"base.ui.menu.slots.a11y.repair_hint": "Generates missing previews and replaces unreadable images; saves stay unchanged",
		"base.ui.menu.slots.a11y.cancel": "Cancel",
		"base.ui.menu.slots.a11y.rename_hint": "Type a save name; empty clears it; Enter saves, Esc cancels",
		"base.ui.menu.slots.a11y.delete_hint": "Asks for confirmation, then removes the save and its name",
		"base.ui.menu.slots.a11y.confirm_hint": "Permanently delete, or cancel",
		"base.ui.campaign.save_corrupt": "This save is corrupt and cannot be loaded.",
		"base.ui.menu.hint.blueprint_editor": "Voxel blueprint editor.",
		"base.ui.menu.hint.terrain_preview": "Phase 0 terrain streaming demo.",
		"base.ui.menu.hint.multiplayer": "Needs a running server: start townsmith-server --listen PORT first.",
		"base.ui.menu.hint.settings": "Master volume, mute, and window mode.",
		"base.ui.menu.hint.quit": "Closes the game.",
		"base.ui.menu.settings.title": "Settings",
		"base.ui.menu.settings.body": "Master volume, mute, and window mode. Saved for this installation.",
		"base.ui.menu.settings.close": "Close",
		"base.ui.menu.settings.volume": "Master volume",
		"base.ui.menu.settings.volume_value": "{value}%",
		"base.ui.menu.settings.mute": "Mute",
		"base.ui.menu.settings.window": "Window mode",
		"base.ui.menu.settings.window.windowed": "Windowed",
		"base.ui.menu.settings.window.fullscreen": "Fullscreen",
		"base.ui.menu.settings.window.borderless": "Borderless",
		"base.ui.menu.settings.vsync": "VSync",
		"base.ui.menu.settings.vsync.on": "On",
		"base.ui.menu.settings.vsync.off": "Off",
		"base.ui.menu.settings.fps_cap": "FPS cap",
		"base.ui.menu.settings.fps_cap.0": "Uncapped",
		"base.ui.menu.settings.fps_cap.30": "30 FPS",
		"base.ui.menu.settings.fps_cap.60": "60 FPS",
		"base.ui.menu.settings.fps_cap.120": "120 FPS",
		"base.ui.menu.settings.fps_cap.144": "144 FPS",
		"base.ui.menu.settings.fps_cap.240": "240 FPS",
		"base.ui.menu.settings.ui_scale": "UI scale",
		"base.ui.menu.settings.ui_scale.100": "100%",
		"base.ui.menu.settings.ui_scale.125": "125%",
		"base.ui.menu.settings.ui_scale.150": "150%",
		"base.ui.menu.settings.sensitivity": "Mouse sensitivity",
		"base.ui.menu.settings.invert_y": "Invert Y",
		"base.ui.menu.settings.language": "Language",
		"base.ui.menu.settings.invert_y.on": "On",
		"base.ui.menu.settings.invert_y.off": "Off",
		"base.ui.menu.settings.movement": "Movement keys",
		"base.ui.menu.settings.movement.wasd": "WASD",
		"base.ui.menu.settings.movement.arrows": "Arrow keys",
		"base.ui.menu.settings.movement.custom": "Custom",
		"base.ui.menu.settings.rebind": "Rebind movement keys",
		"base.ui.menu.settings.capture.forward": "Press a key for Forward…",
		"base.ui.menu.settings.capture.back": "Press a key for Back…",
		"base.ui.menu.settings.capture.left": "Press a key for Left…",
		"base.ui.menu.settings.capture.right": "Press a key for Right…",
		"base.ui.menu.settings.capture.hint": "Esc cancels.",
		"base.ui.menu.settings.capture.conflict": "That key is already used for movement.",
		"base.ui.menu.settings.capture.reserved": "That key is reserved for menus.",
		"base.ui.menu.settings.capture.canceled": "Key capture canceled.",
		"base.ui.menu.settings.capture.done": "Movement keys updated.",
		"base.ui.menu.settings.color_mode": "Color mode",
		"base.ui.menu.settings.color_mode.off": "Off",
		"base.ui.menu.settings.color_mode.high_contrast": "High contrast",
		"base.ui.menu.settings.color_mode.protanopia": "Protanopia",
		"base.ui.menu.settings.color_mode.deuteranopia": "Deuteranopia",
		"base.ui.menu.settings.color_mode.tritanopia": "Tritanopia",
		"base.ui.menu.settings.autosave": "Autosave",
		"base.ui.menu.settings.autosave.0": "Off",
		"base.ui.menu.settings.autosave.30": "30 seconds",
		"base.ui.menu.settings.autosave.300": "5 minutes",
		"base.ui.menu.settings.autosave.900": "15 minutes",
		"base.ui.menu.settings.reduced_motion": "Reduced motion",
		"base.ui.menu.settings.reduced_motion.on": "On",
		"base.ui.menu.settings.reduced_motion.off": "Off",
		"base.ui.menu.settings.privacy": "Crash reports",
		"base.ui.menu.settings.privacy.off": "Off",
		"base.ui.menu.settings.privacy.ask": "Ask",
		"base.ui.menu.settings.privacy.always": "Always",
		"base.ui.menu.settings.privacy.consent": "Local crash reports only. Off: none. Ask: after a crash. Always: automatic. No upload.",
		"base.ui.menu.a11y.vsync_hint": "Toggles vertical sync; On matches the display refresh rate",
		"base.ui.menu.a11y.fps_cap_hint": "Caps the frame rate; Uncapped follows the display or VSync",
		"base.ui.menu.a11y.ui_scale_hint": "Scales the whole window; 100 percent is the default",
		"base.ui.menu.a11y.sensitivity_hint": "Mouse look multiplier from 0.25 to 3.0",
		"base.ui.menu.a11y.invert_y_hint": "Flips vertical look; Off keeps normal movement",
		"base.ui.menu.a11y.language_hint": "Chooses the interface language; installed packs appear here",
		"base.ui.menu.a11y.movement_hint": "Chooses WASD or arrow keys for camera movement",
		"base.ui.menu.a11y.color_mode_hint": "High contrast or a colorblind palette for UI and editor colors",
		"base.ui.menu.a11y.autosave_hint": "How often the world autosaves; Off disables automatic saves",
		"base.ui.menu.a11y.reduced_motion_hint": "Snaps camera easing and the campaign intro instead of animating them",
		"base.ui.menu.a11y.privacy_hint": "Chooses whether crash reports are written locally; nothing is uploaded",
		"base.ui.menu.a11y.privacy_notice": "Crash report consent",
		"base.ui.menu.settings.reset": "Reset defaults",
		"base.ui.menu.settings.reset_done": "Defaults restored. Save to keep them.",
		"base.ui.menu.settings.save": "Save",
		"base.ui.menu.settings.cancel": "Cancel",
		"base.ui.menu.settings.save_failed": "Could not save settings.",
		"base.ui.menu.footer": "Up/Down or D-pad: focus · Enter/A: open · Esc/B: back",
		# Screen-reader names and bounded descriptions (docs/86 §5).
		"base.ui.menu.a11y.menu": "Main menu",
		"base.ui.menu.a11y.hint": "Selected item help",
		"base.ui.menu.a11y.footer": "Controls",
		"base.ui.menu.a11y.settings_body": "Settings details",
		"base.ui.menu.a11y.volume_hint": "Master volume, 0 to 100 percent",
		"base.ui.menu.a11y.volume_value": "Master volume value",
		"base.ui.menu.a11y.mute_hint": "Silences all game audio",
		"base.ui.menu.a11y.rebind_hint": "Captures the next key for each movement action; Escape cancels.",
		"base.ui.menu.a11y.capture": "Key capture",
		"base.ui.menu.a11y.capture_idle": "Not capturing.",
		"base.ui.menu.a11y.window_hint": "Windowed, fullscreen, or borderless; saved with Save.",
		"base.ui.menu.a11y.save_hint": "Saves volume and mute, then closes settings",
		"base.ui.menu.a11y.cancel_hint": "Discards changes and closes settings",
		"base.ui.menu.a11y.status": "Settings status",
		"base.ui.menu.a11y.status_idle": "No error",
		# Fail-closed content-mismatch overlay (docs/05 §Content-mismatch client screen).
		"base.ui.content_mismatch.title": "Content mismatch",
		"base.ui.content_mismatch.code": "Server code: {value}",
		"base.ui.content_mismatch.message": "Server message: {value}",
		"base.ui.content_mismatch.client_hash": "Client content hash: {value}",
		"base.ui.content_mismatch.none": "(none)",
		"base.ui.content_mismatch.instruction": "Install the server's exact content pack (the pack whose content hash matches the server's pin), then reconnect.",
		"base.ui.content_mismatch.safety": "This screen does not download, substitute, or save content. The server refused hello, so no session or world state was loaded.",
		"base.ui.content_mismatch.retry": "Retry",
		"base.ui.content_mismatch.quit": "Quit",
	},
	"de": {
		# Bürgerpanel.
		"base.ui.citizen.title": "Bürger",
		"base.ui.citizen.close_hint": "F2 oder Esc zum Schließen",
		"base.ui.citizen.no_selection": "Kein Zuhause ausgewählt.",
		"base.ui.citizen.no_selection_hint": "Rechtsklick auf ein fertiges Haus, um die Bewohner zu sehen.",
		"base.ui.citizen.selection_unavailable": "Die ausgewählte Platzierung ist nicht mehr verfügbar.",
		"base.ui.citizen.no_named": "Keine benannten Bewohner (leer stehend oder noch nicht synchronisiert).",
		"base.ui.citizen.resident_line": "· {name}  (Platz {slot}, Alter {age}, {employment})",
		"base.ui.citizen.employed": "beschäftigt",
		"base.ui.citizen.unemployed": "arbeitslos",
		"base.ui.citizen.household": "Haushalt",
		"base.ui.citizen.household_line": "{residents} / {capacity} Bewohner · {employed} beschäftigt",
		"base.ui.citizen.commute_income": "Arbeitsweg {commute} m · Einkommen {income}/Tag",
		"base.ui.citizen.needs": "Essen {food}% · Wasser {water}% · Ruhe {rest}%",
		"base.ui.citizen.household_unavailable": "Haushaltsdaten sind noch nicht verfügbar.",

		# HUD-Körper.
		"base.ui.hud.mayor.title": "Townsmith — Bürgermeistermodus  (Seed {seed})",
		"base.ui.hud.architect.title": "Townsmith — Architektenansicht (schreibgeschützt)  (Seed {seed})",
		"base.ui.hud.blueprint": "Bauplan: {name}",
		"base.ui.hud.blueprint_mayor": "Bauplan: {name}  ·  {rooms} Räume  ·  Kapazität {capacity}",
		"base.ui.hud.structure": "Tragwerk: —",
		"base.ui.hud.structure_valid": "Tragwerk: {system}  {stories}/{max_stories} Geschosse · Spannweite {span}/{max_span} m · Fundament {foundation}/{required} m",
		"base.ui.hud.structure_invalid": "Tragwerk: {system}  UNGÜLTIG: {error} ({code})",
		"base.ui.hud.selected_none": "Auswahl: keine",
		"base.ui.hud.selected": "Ausgewählt #{id}: {name}  ·  {rooms} Räume  ·  Kapazität {capacity}  ·  {jobs} Stellen  ·  {footprint}",
		"base.ui.hud.valid": "GÜLTIG",
		"base.ui.hud.invalid": "UNGÜLTIG: {error}",
		"base.ui.hud.target": "Ziel ({x}, {z})  Drehung {rotation}°  {state}",
		"base.ui.hud.placements": "Platzierungen: {placements}   Straßen: {roads}   Grundstücke: {lots}   Siedlungen: {settlements}   Geländebearbeitungen: {edits}",
		"base.ui.hud.city": "Stadt: Bevölkerung {population} / Wohnraum {housing} ({vacant} frei) · Arbeitsplätze {jobs} ({employed} beschäftigt) · Zufriedenheit {happiness}",
		"base.ui.hud.needs": "Bedarf: {needs}",
		"base.ui.hud.treasury": "Staatskasse: {treasury}",
		"base.ui.hud.construction": "Bau: {active} aktiv / {stalled} stockend   Crew: {crew}/{capacity}   Gewerke: {trades}   Material: {materials} L   Speichern: {save}   {clock}",
		"base.ui.hud.clock_developer": "Uhr: Entwickler",
		"base.ui.hud.clock_campaign": "Uhr: Kampagne · {seconds} s/Tag · Tag {day}",

		# HUD-Statusblock.
		"base.ui.hud.age": "Zeitalter: {value}",
		"base.ui.hud.age_final": "{age} · letztes Zeitalter",
		"base.ui.hud.age_next": "{age} · als Nächstes {next} bei {threshold} ({progress} %)",
		"base.ui.hud.research_line": "Forschung: {value}",
		"base.ui.hud.research": "{points} Pkt. · {completed}/{total} Techs · +{rate}/Tag",
		"base.ui.hud.tutorial_line": "Tutorial: {value}",
		"base.ui.hud.tutorial_complete": "{completed}/{total} · abgeschlossen",
		"base.ui.campaign.title": "Erste Siedlung",
		"base.ui.campaign.progress": "{completed}/{total}",
		"base.ui.campaign.complete": "Siedlung gegründet",
		"base.ui.campaign.population": "Bevölkerung {population}",
		"base.ui.campaign.next": "Nächster Schritt: {title}",
		"base.ui.campaign.hint": "Fünf Schritte gründen die Siedlung.",
		"base.ui.campaign.hint.lumber_camp": "Wähle ein Arbeitsgebäude und drücke I für einen Holzfäller.",
		"base.ui.campaign.hint.farm": "Wähle ein Arbeitsgebäude und drücke I für einen Bauernhof.",
		"base.ui.campaign.hint.well": "Wähle ein fertiges Arbeitsgebäude und drücke U für Wasser.",
		"base.ui.campaign.hint.house": "Platziere ein Startwohnhaus und warte, bis der Bau fertig ist.",
		"base.ui.campaign.hint.school": "Wähle ein fertiges Arbeitsgebäude und drücke K für eine Schule.",
		"base.ui.campaign.welcome": "Gründungsort markiert. Platziere ein Startgebäude und drücke I für einen Holzfäller.",
		"base.ui.campaign.site_marker": "Gründungsort",
		"base.ui.campaign.a11y.name": "Ziele der ersten Siedlung",
		"base.ui.campaign.a11y.founded": "Gegründet",
		"base.ui.campaign.a11y.not_founded": "Nicht gegründet",
		"base.ui.campaign.a11y.progress": "Schrittfortschritt",
		"base.ui.campaign.a11y.done": "Erledigt: ",
		"base.ui.campaign.a11y.next": "Nächster Schritt: ",
		"base.ui.campaign.a11y.pending": "Ausstehend: ",
		"base.ui.campaign.a11y.step_hint": "Anweisung zum aktuellen Schritt",
		"base.ui.campaign.toast.complete": "Ziel erfüllt: {title}",
		"base.ui.campaign.toast.first_resident": "Die ersten Bewohner sind eingezogen.",
		"base.ui.campaign.toast.all_complete": "Siedlung gegründet — freies Spiel freigeschaltet.",
		"base.ui.campaign.toast.press": "Drücke {key} für: {title}",
		"base.ui.campaign.free_play_hint": "Freies Spiel: Baue Straßen, Wohnungen und Arbeitsplätze. Drücke F1 für das Dashboard.",
		"base.ui.campaign.skip_on": "Tutorial ausgeblendet. Shift+K zeigt es wieder an.",
		"base.ui.campaign.skip_off": "Tutorial ab dem aktuellen Schritt wieder eingeblendet.",
		"base.ui.campaign.a11y.free_play_hint": "Hinweis zum freien Spiel. Baue Straßen, Wohnungen und Arbeitsplätze. Drücke F1 für das Dashboard.",
		"base.ui.pause.title": "Pausiert",
		"base.ui.pause.resume": "Fortsetzen",
		"base.ui.pause.save": "Jetzt speichern",
		"base.ui.pause.save_slot": "In Slot {slot} speichern",
		"base.ui.pause.main_menu": "Hauptmenü",
		"base.ui.pause.quit": "Beenden",
		"base.ui.pause.restart": "Stadt neu starten",
		"base.ui.pause.restart.title": "Stadt neu starten?",
		"base.ui.pause.restart.body": "Diese Siedlung verwerfen und eine neue Stadt am Gründungsort starten?",
		"base.ui.pause.restart.confirm": "Neu starten",
		"base.ui.pause.restart.cancel": "Abbrechen",
		"base.ui.pause.restart_failed": "Neustart fehlgeschlagen.",
		# Bestätigung zum Verlassen ins Hauptmenü (docs/97 Wave 78).
		"base.ui.pause.quit_confirm.title": "Zum Hauptmenü zurückkehren?",
		"base.ui.pause.quit_confirm.body": "Zum Hauptmenü zurückkehren? Der letzte Spielstand bleibt erhalten.",
		"base.ui.pause.quit_confirm.body_dirty": "Ungespeicherte Änderungen gehen verloren.",
		"base.ui.pause.quit_confirm.confirm": "Hauptmenü",
		"base.ui.pause.quit_confirm.cancel": "Abbrechen",
		"base.ui.pause.hint": "Tab/Hoch/Runter oder D-Pad: Fokus · Links/Rechts: Wert · Enter/A: wählen · Esc/B: fortsetzen",
		"base.ui.pause.saved": "Gespeichert.",
		"base.ui.pause.saved_slot": "Slot {slot} gespeichert",
		"base.ui.pause.save_failed": "Speichern fehlgeschlagen.",
		# Eigenständiger Dialog „Speichern unter“ (docs/97).
		"base.ui.pause.save_as": "Speichern unter…",
		"base.ui.pause.save_as.title": "Speichern unter",
		"base.ui.pause.save_as.hint": "Wähle einen Slot, gib einen Namen ein und speichere.",
		"base.ui.pause.save_as.name": "Name",
		"base.ui.pause.save_as.name_placeholder": "Name (optional)",
		"base.ui.pause.save_as.row": "Slot {slot} · {detail}",
		"base.ui.pause.save_as.empty": "Leer",
		"base.ui.pause.save_as.unnamed": "Unbenannt",
		"base.ui.pause.save_as.occupied": "Belegt",
		"base.ui.pause.save_as.meta": "Bev. {population} · Tag {day}",
		"base.ui.pause.save_as.save": "Speichern",
		"base.ui.pause.save_as.cancel": "Abbrechen",
		"base.ui.pause.save_as.overwrite.title": "Slot {slot} überschreiben?",
		"base.ui.pause.save_as.overwrite.body": "Slot {slot} enthält bereits einen Spielstand. Überschreiben ersetzt ihn.",
		"base.ui.pause.save_as.overwrite.confirm": "Überschreiben",
		"base.ui.pause.save_as.overwrite.cancel": "Abbrechen",
		"base.ui.pause.save_as.saved": "Slot {slot} gespeichert",
		"base.ui.pause.save_as.failed": "Speichern fehlgeschlagen.",
		"base.ui.pause.a11y.save_as": "Öffnet den Dialog „Speichern unter“ zur Slot- und Namenswahl",
		"base.ui.pause.save_as.a11y.title": "Dialog „Speichern unter“",
		"base.ui.pause.save_as.a11y.hint": "Wähle einen Slot, gib einen Namen ein und speichere.",
		"base.ui.pause.save_as.a11y.row": "Slot {slot}: {detail}",
		"base.ui.pause.save_as.a11y.name": "Speichername",
		"base.ui.pause.save_as.a11y.save": "Speichert die Siedlung im gewählten Slot",
		"base.ui.pause.save_as.a11y.cancel": "Schließt „Speichern unter“ ohne zu schreiben",
		"base.ui.pause.save_as.a11y.overwrite": "Bestätigt das Überschreiben des belegten Slots",
		"base.ui.pause.save_as.a11y.overwrite_cancel": "Behält den vorhandenen Spielstand im Slot",
		"base.ui.pause.save_as.a11y.overwrite_body": "Überschreibwarnung",
		"base.ui.pause.save_as.a11y.status": "Status von „Speichern unter“",
		# Speicheranzeige (docs/94 §31): kurzer Erfolg, bleibender Fehler.
		"base.ui.save.saving": "Speichern…",
		"base.ui.save.saved": "Gespeichert {time} · Slot {slot}",
		"base.ui.save.failed": "Speichern fehlgeschlagen",
		"base.ui.save.retry": "R oder Eingabetaste zum Wiederholen.",
		"base.ui.pause.a11y.title": "Spiel pausiert",
		"base.ui.pause.a11y.resume": "Schließt das Pausenmenü und kehrt zum Spiel zurück",
		"base.ui.pause.a11y.save": "Speichert die Siedlung sofort",
		"base.ui.pause.a11y.save_slot": "Speichert die Siedlung in Slot {slot}",
		"base.ui.pause.a11y.main_menu": "Setzt das Spiel fort und öffnet das Hauptmenü",
		"base.ui.pause.a11y.quit": "Beendet das Spiel",
		"base.ui.pause.a11y.restart": "Startet eine neue Stadt am Gründungsort; ungespeicherte Änderungen gehen verloren",
		"base.ui.pause.a11y.restart_confirm": "Verwirft die aktuelle Stadt und startet eine neue",
		"base.ui.pause.a11y.restart_cancel": "Behält die aktuelle Stadt",
		"base.ui.pause.a11y.restart_body": "Neustart-Warnung",
		"base.ui.pause.a11y.quit_confirm_body": "Hauptmenü-Warnung",
		"base.ui.pause.a11y.quit_confirm_confirm": "Verlässt die Welt und öffnet das Hauptmenü",
		"base.ui.pause.a11y.quit_confirm_cancel": "Behält die aktuelle Welt geöffnet",
		"base.ui.pause.a11y.hint": "Pausenmenü-Steuerung",
		"base.ui.pause.a11y.status": "Status des Pausenmenüs",
		"base.ui.pause.settings": "Spiel & Audio",
		"base.ui.pause.volume": "Lautstärke",
		"base.ui.pause.autosave": "Automatisch speichern",
		"base.ui.pause.mute": "Stummschalten",
		"base.ui.pause.a11y.volume": "Master-Lautstärke, {volume} Prozent",
		"base.ui.pause.a11y.autosave": "Speicherintervall: {value}",
		"base.ui.pause.a11y.mute": "Alle Spielgeräusche stummschalten ({state})",
		"base.ui.pause.a11y.on": "ein",
		"base.ui.pause.a11y.off": "aus",
		"base.ui.pause.opened": "Pausiert. Fortsetzen ist fokussiert.",
		"base.ui.pause.a11y.panel": "Pausenmenü-Dialog",
		"base.ui.pause.settings_button": "Einstellungen",
		"base.ui.pause.a11y.settings_disabled": "Alle Einstellungen sind im Hauptmenü. Audio und Speicherintervall sind in diesem Pausenmenü einstellbar.",
		"base.ui.pause.settings_notice": "Alle Einstellungen: Hauptmenü. Audio und Speicherintervall sind unten einstellbar.",
		"base.ui.pause.a11y.settings_notice": "Einstellungshinweis",
		"base.ui.pause.a11y.audio": "Spiel- und Audioeinstellungen",
		"base.ui.pause.a11y.volume_label": "Lautstärke-Beschriftung",
		"base.ui.pause.a11y.autosave_label": "Speicherintervall-Beschriftung",
		"base.ui.pause.settings.saved": "Audioeinstellungen gespeichert.",
		"base.ui.pause.settings.failed": "Audioeinstellungen konnten nicht gespeichert werden.",
		"base.ui.campaign.free_play": "Siedlung gegründet — freies Spiel freigeschaltet.",
		"base.ui.hud.tutorial_next": "{completed}/{total} · {title}",
		"base.ui.hud.commute": "Arbeitsweg {commute} m · Löhne {wages}/Tag",
		"base.ui.hud.industry": "Industrie: {value}",
		"base.ui.hud.industry_value": "Holz {wood} · Nahrung {food} · Felle {hides} · Versorgung {supply} %",
		"base.ui.hud.utilities": "Versorgung: {value}",
		"base.ui.hud.utilities_value": "Wasser {water} % ({water_sites} Stellen) · Strom {power} % ({power_sites} Stellen)",
		"base.ui.hud.civic": "Bürgerdienste: {value}",
		"base.ui.hud.civic_value": "Schule {school} % · Klinik {clinic} % · Feuerwehr {fire} % · Polizei {police} % · +{research} Forschung/Tag",
		"base.ui.hud.traffic": "Verkehr: {value}",
		"base.ui.hud.traffic_value": "{nodes} Knoten · {edges} Kanten · {length} m · {cars} Fahrzeuge",
		"base.ui.hud.treasury_value": "{balance} Saldo · {net}/Tag · Steuer {tax}/{business}",
		"base.ui.hud.treasury_debt": "{value} · Schulden {debt}",
		"base.ui.hud.treasury_bankrupt": "BANKROTT · {value}",
		"base.ui.hud.needs_value": "Essen {food} % · Wasser {water} % · Ruhe {rest} %",
		"base.ui.hud.citizens_near": "Bürger in der Nähe: {active} aktiv · {detailed} detailliert · {near} nah · {far} fern",
		"base.ui.heatmap.status": "Stadtteil-Heatmap: {state} · {cells} Zellen · Spitze {peak}",
		"base.ui.heatmap.on": "an",
		"base.ui.heatmap.off": "aus",
		"base.ui.heatmap.metric_line": "Kennzahl: {metric} · Spitze {peak} · Umschalt+F7 wechselt",
		"base.ui.heatmap.metric.population": "Bevölkerung",
		"base.ui.heatmap.metric.jobs": "Arbeitsplätze",
		"base.ui.heatmap.metric.happiness": "Zufriedenheit",
		"base.ui.heatmap.legend": "{metric} · Niedrig → Hoch · dunkles Violett bis helles Gelb · 512 m Radius · 32 m Zellen",
		"base.ui.heatmap.empty": "Keine Daten im Umkreis",
		"base.ui.heatmap.unavailable": "Stadtteil-Heatmap nicht verfügbar: {code}",

		# District overview (developer panel) settlement member block.
		"base.ui.district.members.unowned": "Ohne Eigentümer",
		"base.ui.district.members.owner": "Eigentümer #{id} · {role}",
		"base.ui.district.members.owner_named": "Eigentümer {name} (#{id}) · {role}",
		"base.ui.district.members.row": "#{id} {role} · {permissions}",
		"base.ui.district.members.row_named": "{name} (#{id}) {role} · {permissions}",
		"base.ui.district.members.no_permissions": "keine Berechtigungen",
		"base.ui.district.members.permission.build": "bauen",
		"base.ui.district.members.permission.manage": "verwalten",
		"base.ui.district.members.permission.tax": "Steuern",
		"base.ui.district.members.permission.members": "Mitglieder",
		# Read-only settlement screen (docs/85 §7). Namen, IDs und Codes bleiben
		# roh; Rollen und Berechtigungen nutzen lokalisierte Anzeigenamen.
		"base.ui.settlement_screen.title": "Siedlungen",
		"base.ui.settlement_screen.authority": "Autorität: {mode}",
		"base.ui.settlement_screen.authority_local": "Lokal",
		"base.ui.settlement_screen.authority_connected": "Verbunden",
		"base.ui.settlement_screen.world_checksum": "Weltprüfsumme: {checksum}",
		"base.ui.settlement_screen.connected_status": "Verbunden mit {host}:{port} · Spieler {name}",
		"base.ui.settlement_screen.page": "Seite {page} von {pages} · {count} von {total}",
		"base.ui.settlement_screen.row": "{name}  ·  #{id}  ·  {owner}  ·  Steuer {tax}%  ·  Rev. {revision}  ·  {members} Mitglieder",
		"base.ui.settlement_screen.owner": "{name} #{id}",
		"base.ui.settlement_screen.owner_unknown": "#{id}",
		"base.ui.settlement_screen.owner_unowned": "herrenlos",
		"base.ui.settlement_screen.owner_label": "Eigentümer: {owner}",
		"base.ui.settlement_screen.person": "{name} #{id}",
		"base.ui.settlement_screen.person_unknown": "#{id}",
		"base.ui.settlement_screen.member": "{person} · {role} · {permissions}",
		"base.ui.settlement_screen.detail_title": "{name} (#{id})",
		"base.ui.settlement_screen.detail_center": "Zentrum ({x}, {z}) · Radius {radius} m",
		"base.ui.settlement_screen.detail_tax": "Steuer: {tax}%",
		"base.ui.settlement_screen.detail_revision": "Mitgliedschaftsrevision: {revision}",
		"base.ui.settlement_screen.detail_members": "Mitglieder ({count})",
		"base.ui.settlement_screen.detail_no_members": "Keine Mitglieder.",
		"base.ui.settlement_screen.detail_empty": "Wähle eine Siedlung zur Ansicht.",
		"base.ui.settlement_screen.footer_more": "+{count} weitere",
		"base.ui.settlement_screen.footer_end": "Ende der Liste",
		"base.ui.settlement_screen.footer.keyboard": "Tastatur: Tab Gruppe · ↑/↓ bewegen · Eingabe bestätigen · Esc zurück · Bild↑/↓ blättern",
		"base.ui.settlement_screen.footer.gamepad": "Gamepad: {bindings}",
		"base.ui.settlement_screen.footer.rename": "Umbenennen: {bindings} · {save} speichert · Bildschirmtastatur öffnet am Feld",
		"base.ui.settlement_screen.footer.rename_keyboard": "Umbenennen: Tab wechselt · Eingabe speichert · Esc bricht ab",
		"base.ui.settlement_screen.help": "Seiten: Bild↑/↓ · Zeilen: ↑/↓ oder 1–8 · Aktionen: C/N/T/Y/I/M/Entf/X",
		"base.ui.settlement_screen.help_connected": "Seiten: Bild↑/↓ · Zeilen: ↑/↓ oder 1–8 · Verbunden: N umbenennen · T Steuern",
		"base.ui.settlement_screen.empty": "Keine Siedlungen in dieser Welt.",
		"base.ui.settlement_screen.unavailable": "Siedlungen nicht verfügbar ({code}).",
		"base.ui.settlement_screen.projection": "Prognostizierter lokaler Multiplikator: x{multiplier} (Vorschau, D-039 vorgeschlagen)",
		"base.ui.settlement_screen.projection_unavailable": "Prognostizierter lokaler Multiplikator: nicht verfügbar ({code})",
		"base.ui.settlement_screen.projection_connected": "Prognostizierter lokaler Multiplikator: nicht verfügbar (verbundener Modus)",
		"base.ui.settlement_screen.stale.badge": "Veraltete Revision: {old} → {fresh}. Vor Änderungen neu laden.",
		"base.ui.settlement_screen.stale.retry": "Neu laden",
		"base.ui.settlement_screen.stale.hint": "Die frische Revision laden und diese Warnung schließen.",
		"base.ui.settlement_screen.stale.a11y": "Die ausgewählte Siedlung wurde auf dem Server geändert. Zum Fortfahren neu laden.",
		"base.ui.settlement_screen.reason.stale_revision": "Die Siedlung vor Änderungen neu laden.",
		"base.ui.settlement_screen.permissions_none": "keine Berechtigungen",
		"base.ui.settlement_screen.permission.build": "bauen",
		"base.ui.settlement_screen.permission.manage": "verwalten",
		"base.ui.settlement_screen.permission.tax": "Steuern",
		"base.ui.settlement_screen.permission.members": "Mitglieder",
		"base.ui.settlement_screen.role.owner": "Eigentümer",
		"base.ui.settlement_screen.role.manager": "Verwalter",
		"base.ui.settlement_screen.role.builder": "Bauleiter",
		"base.ui.settlement_screen.role.member": "Mitglied",
		"base.ui.settlement_screen.action.claim": "Beanspruchen",
		"base.ui.settlement_screen.action.rename": "Umbenennen",
		"base.ui.settlement_screen.action.tax": "Steuer +5%",
		"base.ui.settlement_screen.action.transfer": "Übertragen",
		"base.ui.settlement_screen.action.invite": "Einladen",
		"base.ui.settlement_screen.action.cycle_role": "Rolle wechseln",
		"base.ui.settlement_screen.action.remove_member": "Mitglied entfernen",
		"base.ui.settlement_screen.action.release": "Freigeben",
		"base.ui.settlement_screen.action.button": "{key} {action}",
		"base.ui.settlement_screen.action.button_disabled": "{key} {action} · {reason}",
		"base.ui.settlement_screen.action.result_ok": "{action} angenommen (Revision {revision})",
		"base.ui.settlement_screen.action.result_failed": "{action} abgelehnt: {code} (Revision {revision})",
		"base.ui.settlement_screen.action.confirm_remove": "Erneut Entf drücken, um {person} zu entfernen.",
		"base.ui.settlement_screen.action.confirm_release": "Erneut X drücken, um {name} #{id} freizugeben.",
		"base.ui.settlement_screen.action.cancelled": "Aktion abgebrochen.",
		"base.ui.settlement_screen.rename.title": "Siedlung #{id} umbenennen",
		"base.ui.settlement_screen.rename.count": "{count}/48 Zeichen",
		"base.ui.settlement_screen.rename.save": "Speichern",
		"base.ui.settlement_screen.rename.cancel": "Abbrechen",
		"base.ui.settlement_screen.rename.empty": "Der Name darf nicht leer sein.",
		"base.ui.settlement_screen.rename.too_long": "Der Name darf höchstens 48 Zeichen haben.",
		"base.ui.settlement_screen.rename.unchanged": "Der Name ist unverändert.",
		"base.ui.settlement_screen.rename.invalid": "Der Name enthält Steuerzeichen.",
		"base.ui.settlement_screen.rename.error": "{reason} ({code})",
		"base.ui.settlement_screen.rename.rejected": "Umbenennen fehlgeschlagen: {reason}",
		"base.ui.settlement_screen.paging.prev": "◀ Zurück",
		"base.ui.settlement_screen.paging.next": "Weiter ▶",
		"base.ui.settlement_screen.roster.title_invite": "{name} (#{id}) einladen",
		"base.ui.settlement_screen.roster.title_transfer": "{name} (#{id}) übertragen",
		"base.ui.settlement_screen.roster.count": "{count} Spieler · {total} registriert",
		"base.ui.settlement_screen.roster.row": "{name} #{id}",
		"base.ui.settlement_screen.roster.empty": "Keine geeigneten Spieler.",
		"base.ui.settlement_screen.roster.hint": "Tastatur: ↑/↓ bewegen · Eingabe auswählen · Esc abbrechen",
		"base.ui.settlement_screen.roster.hint_gamepad": "Gamepad: {bindings}",
		"base.ui.settlement_screen.roster.cancel": "Abbrechen",
		"base.ui.settlement_screen.a11y.title_description": "Siedlungsliste, ausgewählte Siedlungsdetails, Mitglieder und Aktionen.",
		"base.ui.settlement_screen.a11y.header": "Bildschirmkopf",
		"base.ui.settlement_screen.a11y.header_idle": "Autoritätsmodus und Weltprüfsumme.",
		"base.ui.settlement_screen.a11y.list": "Siedlungsliste",
		"base.ui.settlement_screen.a11y.list_description": "Siedlungen nach ID. Hoch/runter wählt; Bild auf/ab blättert.",
		"base.ui.settlement_screen.a11y.list_selected": "{row} Ausgewählte Siedlung; hoch und runter bewegt die Auswahl.",
		"base.ui.settlement_screen.a11y.detail": "Details der ausgewählten Siedlung",
		"base.ui.settlement_screen.a11y.detail_empty": "Keine Siedlung ausgewählt.",
		"base.ui.settlement_screen.a11y.member_hint": "Wählt dieses Mitglied für Rollen- oder Entfernungsaktionen aus.",
		"base.ui.settlement_screen.a11y.paging_prev": "Vorherige Seite",
		"base.ui.settlement_screen.a11y.paging_prev_hint": "Zeigt die vorherige Seite der Siedlungen.",
		"base.ui.settlement_screen.a11y.paging_next": "Nächste Seite",
		"base.ui.settlement_screen.a11y.paging_next_hint": "Zeigt die nächste Seite der Siedlungen.",
		"base.ui.settlement_screen.a11y.page": "Seitenposition",
		"base.ui.settlement_screen.a11y.page_idle": "Keine Seite geladen.",
		"base.ui.settlement_screen.a11y.action_hint": "{action} für die ausgewählte Siedlung.",
		"base.ui.settlement_screen.a11y.action_disabled": "{action} ist nicht verfügbar: {reason}.",
		"base.ui.settlement_screen.a11y.status": "Status und Fehler",
		"base.ui.settlement_screen.a11y.status_idle": "Keine Statusmeldung.",
		"base.ui.settlement_screen.a11y.footer": "Steuerung",
		"base.ui.settlement_screen.a11y.footer_idle": "Steuerungshinweise erscheinen hier.",
		"base.ui.settlement_screen.a11y.rename.dialog": "Siedlung umbenennen",
		"base.ui.settlement_screen.a11y.rename.dialog_description": "Geben Sie einen neuen Siedlungsnamen ein und speichern oder brechen Sie ab.",
		"base.ui.settlement_screen.a11y.rename.field": "Siedlungsname",
		"base.ui.settlement_screen.a11y.rename.field_description": "Zwischen 1 und 48 Zeichen; Eingabe speichert.",
		"base.ui.settlement_screen.a11y.rename.count": "Zeichenanzahl",
		"base.ui.settlement_screen.a11y.rename.count_idle": "Noch keine Zeichenanzahl.",
		"base.ui.settlement_screen.a11y.rename.error": "Umbenennungsfehler",
		"base.ui.settlement_screen.a11y.rename.no_error": "Kein Umbenennungsfehler.",
		"base.ui.settlement_screen.a11y.rename.cancel": "Umbenennen abbrechen",
		"base.ui.settlement_screen.a11y.rename.cancel_hint": "Schließt den Dialog ohne zu speichern.",
		"base.ui.settlement_screen.a11y.rename.save": "Namen speichern",
		"base.ui.settlement_screen.a11y.rename.save_hint": "Speichert den Siedlungsnamen.",
		"base.ui.settlement_screen.a11y.rename.hint": "Umbenennungssteuerung",
		"base.ui.settlement_screen.a11y.rename.hint_idle": "Steuerungshinweise zum Umbenennen erscheinen hier.",
		"base.ui.settlement_screen.a11y.roster.dialog": "Spielerliste",
		"base.ui.settlement_screen.a11y.roster.dialog_description": "Wählen Sie einen Spieler und drücken Sie Eingabe, oder brechen Sie ab.",
		"base.ui.settlement_screen.a11y.roster.list": "Berechtigte Spieler",
		"base.ui.settlement_screen.a11y.roster.list_description": "Spieler, die Sie wählen können. Hoch und runter bewegt; Eingabe wählt; Escape bricht ab.",
		"base.ui.settlement_screen.a11y.roster.selected": "{row} Ausgewählter Spieler; Eingabe bestätigt.",
		"base.ui.settlement_screen.a11y.roster.count": "Listenanzahl",
		"base.ui.settlement_screen.a11y.roster.count_idle": "Keine Spielerliste geöffnet.",
		"base.ui.settlement_screen.a11y.roster.empty": "Leere Spielerliste",
		"base.ui.settlement_screen.a11y.roster.empty_idle": "Berechtigte Spieler erscheinen hier.",
		"base.ui.settlement_screen.a11y.roster.hint": "Listensteuerung",
		"base.ui.settlement_screen.a11y.roster.hint_idle": "Steuerungshinweise zur Spielerliste erscheinen hier.",
		"base.ui.settlement_screen.confirm.title.release": "Siedlung #{id} freigeben?",
		"base.ui.settlement_screen.confirm.title.transfer": "Siedlung #{id} übertragen?",
		"base.ui.settlement_screen.confirm.title.remove_member": "Mitglied aus #{id} entfernen?",
		"base.ui.settlement_screen.confirm.settlement": "Siedlung: {name} (#{id})",
		"base.ui.settlement_screen.confirm.owner": "Eigentümer: {owner}",
		"base.ui.settlement_screen.confirm.target": "Neuer Eigentümer: {target}",
		"base.ui.settlement_screen.confirm.member": "Mitglied: {target}",
		"base.ui.settlement_screen.confirm.consequence.release": "Eigentümer und alle Mitglieder werden entfernt. Ort und Gebäude bleiben.",
		"base.ui.settlement_screen.confirm.consequence.transfer": "Das Ziel wird Eigentümer; du verlierst die Eigentümersteuerung.",
		"base.ui.settlement_screen.confirm.consequence.remove_member": "Das Mitglied verliert sofort alle Siedlungsrechte.",
		"base.ui.settlement_screen.confirm.cancel": "Abbrechen",
		"base.ui.settlement_screen.confirm.accept.release": "Siedlung freigeben",
		"base.ui.settlement_screen.confirm.accept.transfer": "Eigentum übertragen",
		"base.ui.settlement_screen.confirm.accept.remove_member": "Mitglied entfernen",
		"base.ui.settlement_screen.confirm.hint": "Enter bestätigt · Esc bricht ab",
		"base.ui.settlement_screen.confirm.hint_gamepad": "{bindings} · Abbrechen ist vorausgewählt",
		"base.ui.settlement_screen.confirm.reconfirm": "Der Datensatz hat sich geändert (Revision {revision}). Prüfe ihn und bestätige erneut.",
		"base.ui.settlement_screen.footer.confirm": "Bestätigung offen · Enter bestätigt · Esc bricht ab",
		"base.ui.settlement_screen.footer.confirm_keyboard": "Bestätigung offen · Enter bestätigt · Esc bricht ab",
		"base.ui.settlement_screen.a11y.confirm.dialog": "Siedlungsaktion bestätigen",
		"base.ui.settlement_screen.a11y.confirm.dialog_description": "Destruktive Siedlungsaktion. Abbrechen ist vorausgewählt.",
		"base.ui.settlement_screen.a11y.confirm.body": "Siedlung und Ziel",
		"base.ui.settlement_screen.a11y.confirm.body_idle": "Details zu Siedlung und Ziel erscheinen hier.",
		"base.ui.settlement_screen.a11y.confirm.consequence": "Folge",
		"base.ui.settlement_screen.a11y.confirm.consequence_idle": "Die Folge dieser Aktion erscheint hier.",
		"base.ui.settlement_screen.a11y.confirm.hint": "Bestätigungssteuerung",
		"base.ui.settlement_screen.a11y.confirm.hint_idle": "Steuerungshinweise zur Bestätigung erscheinen hier.",
		"base.ui.settlement_screen.a11y.confirm.cancel": "Abbrechen",
		"base.ui.settlement_screen.a11y.confirm.cancel_hint": "Bestätigung schließen, ohne etwas zu ändern.",
		"base.ui.settlement_screen.a11y.confirm.accept": "Bestätigen",
		"base.ui.settlement_screen.a11y.confirm.accept_hint": "Die ausgewählte destruktive Aktion genau einmal ausführen.",
		"base.ui.settlement_screen.a11y.roster.cancel": "Spielerliste abbrechen",
		"base.ui.settlement_screen.a11y.roster.cancel_hint": "Schließt die Spielerliste, ohne einen Spieler zu wählen.",
		"base.ui.settlement.default_name": "Siedlung {index}",
		"base.ui.settlement_screen.reason.no_core": "lokaler Core nicht verfügbar",
		"base.ui.settlement_screen.reason.no_selection": "Siedlung auswählen",
		"base.ui.settlement_screen.reason.settlement.already_owned": "bereits im Besitz",
		"base.ui.settlement_screen.reason.settlement.unowned": "herrenlos",
		"base.ui.settlement_screen.reason.settlement.owner_required": "Eigentümer kann nicht entfernt werden",
		"base.ui.settlement_screen.reason.settlement.unknown": "Siedlung nicht gefunden",
		"base.ui.settlement_screen.reason.no_player": "kein registrierter Spieler",
		"base.ui.settlement_screen.reason.no_recipient": "kein anderer registrierter Spieler",
		"base.ui.settlement_screen.reason.no_invitee": "kein geeigneter Spieler zum Einladen",
		"base.ui.settlement_screen.reason.no_member": "Mitglied auswählen",
		"base.ui.settlement_screen.reason.connected_unavailable": "Aktion im verbundenen Modus noch nicht verfügbar",
		"base.ui.hud.lifecycle": "Lebenszyklus: Tag {day} · {aged} gealtert · {died} gestorben",
		"base.ui.hud.selected_owner": "  ·  Eigentümer {owner}",
		"base.ui.hud.selected_industry": "  ·  Industrie {kind}",
		"base.ui.hud.selected_utility": "  ·  Versorgung {kinds}",
		"base.ui.hud.selected_service": "  ·  Dienst {kind}",
		"base.ui.hud.selected_stories": "  ·  {system} {stories} Geschosse",
		"base.ui.hud.selected_residents": "  ·  Bewohner {names}",
		"base.ui.hud.wilderness": "Wildnis",

		# Entwickler-Chatpanel. Spielernamen und Nachrichtentexte bleiben roh.
		"base.ui.chat.title": "Chat (Entwicklerpanel)",
		"base.ui.chat.placeholder": "Nachricht (1–{max} Zeichen)",
		"base.ui.chat.send": "Senden",
		"base.ui.chat.help": "Enter: senden · Esc: Entwurf/Fehler löschen · Strg+L: Entwurf fokussieren",
		"base.ui.chat.empty_log": "Noch keine Nachrichten.",
		"base.ui.chat.char_counter": "{count}/{max} Zeichen",
		"base.ui.chat.ignore_added": "Ignoriere {name}",
		"base.ui.chat.ignore_removed": "Ignoriere {name} nicht mehr",
		"base.ui.chat.ignore_list": "Ignorierliste ({count}): {names}",
		"base.ui.chat.ignore_unknown": "Ignoriere {name} nicht",
		"base.ui.chat.ignore_invalid": "Spielernamen haben höchstens {max} Zeichen.",
		"base.ui.chat.ignore_full": "Ignorierliste ist voll ({max} Namen).",
		"base.ui.chat.ignored_count": "Ignoriert: {count}",
		"base.ui.chat.status_signed_in": "Angemeldet als {name} (#{id})",
		"base.ui.chat.status_no_identity": "Keine Identität (set_identity)",
		"base.ui.chat.status.not_sent": "Chat-Nachricht nicht gesendet.",
		"base.ui.chat.error.line": "Fehler: {message} ({code})",
		"base.ui.chat.error.unknown": "Unerwarteter Chatfehler.",
		"base.ui.chat.error.invalid_fallback": "Ungültige Chat-Nachricht.",
		"base.ui.chat.error.empty": "Die Chat-Nachricht ist leer.",
		"base.ui.chat.error.too_long": "Die Chat-Nachricht ist zu lang (maximal {max} Zeichen).",
		"base.ui.chat.error.invalid": "Die Chat-Nachricht enthält ein Steuerzeichen.",
		"base.ui.chat.error.identity": "Vor dem Senden von Chat anmelden.",
		"base.ui.chat.error.not_ready": "Chat ist noch nicht verbunden.",
		"base.ui.chat.error.malformed_sent": "chat_sent-Nutzlast hat einen fehlerhaften Eintrag",
		"base.ui.chat.error.malformed_log": "chat_log-Nutzlast hat keine Eintragsliste",
		"base.ui.chat.error.malformed_entries": "chat_log-Nutzlast hat fehlerhafte Einträge",
		"base.ui.chat.panel_description": "Entwicklerchat: Verlauf, Entwurf und Senden.",
		"base.ui.chat.transcript": "Chatnachrichten",
		"base.ui.chat.transcript_description": "Neue Nachrichten werden unten angehängt.",
		"base.ui.chat.draft": "Nachricht",
		"base.ui.chat.send_hint": "Entwurf senden",
		"base.ui.chat.char_counter_name": "Zeichenanzahl",
		"base.ui.chat.unread_badge": "Ungelesene Nachrichten",
		"base.ui.chat.unread_announcement": "{count} ungelesene Nachrichten",
		"base.ui.chat.help_name": "Tastatursteuerung",
		"base.ui.chat.gamepad_help": "Gamepad-Steuerung",
		"base.ui.chat.status": "Status",

		# Gamepad-Bauablauf und Bauplanbibliothek.
		"base.ui.world.build_pad": "Gamepad: Steuerkreuz/Stick bewegen · X drehen · A platzieren · Y Bibliothek · Start Pause/Speichern",
		"base.ui.world.build_pad_a11y": "Bauleiste",
		"base.ui.world.build_pad_desc": "Stick bewegt den Geist. X dreht. A platziert. Y öffnet die Bibliothek. Start öffnet Pause/Speichern.",
		"base.ui.world.library.title": "Bauplanbibliothek",
		"base.ui.world.library.hint": "Steuerkreuz wählen · A laden · B schließen",
		"base.ui.world.library.close": "Schließen",
		"base.ui.world.library.empty": "Noch keine Baupläne in der Bibliothek.",
		"base.ui.world.library.count": "{count} Bauplan/Baupläne",
		"base.ui.world.library.error": "Bibliothek konnte nicht gelesen werden: {code}",
		"base.ui.world.library.load_failed": "Dieser Bauplan konnte nicht geladen werden.",
		# Modalmeldungen: Auswahl, Platzierung, Crew, Speichern/Laden.
		"base.ui.modal.select_building": "Zuerst ein Gebäude auswählen (RMB)",
		"base.ui.modal.select_building_full": "Zuerst ein Gebäude auswählen (Rechtsklick)",
		"base.ui.modal.no_job_slots": "Dieses Gebäude hat keine Arbeitsplätze",
		"base.ui.modal.cannot_place": "Platzieren nicht möglich: {error}",
		"base.ui.modal.placement_failed": "Platzierung fehlgeschlagen: {error}",
		"base.ui.modal.construction_site": "Baustelle angelegt",
		"base.ui.modal.crew": "Bautrupp: {count}",
		"base.ui.modal.saved": "{placements} Platzierung(en), {edits} Bearbeitung(en), {sites} Baustelle(n), {roads} Straße(n), {lots} Grundstück(e), {settlements} Siedlung(en) nach {path} gespeichert",
		"base.ui.modal.save_failed": "Speichern fehlgeschlagen: {error}",
		"base.ui.modal.load_failed": "Laden fehlgeschlagen: {error}",
		"base.ui.modal.loaded": "{placements} Platzierung(en) aus {path} geladen",
		"base.ui.modal.loaded_mismatch": "{placements} Platzierung(en) geladen, aber {rebuilt} neu aufgebaut",

		# Modalmeldungen: seltene Weltaktionen. Fehler-/Inhalts-IDs und
		# generierte Namen bleiben rohe Parameter; nur der Satz ist übersetzt.
		"base.ui.modal.blueprint_failed": "Bauplan fehlgeschlagen: {path}",
		"base.ui.modal.blueprint_rejected": "Bauplan abgelehnt: {code}",
		"base.ui.modal.blueprint_mesh_empty": "Bauplan-Netz ist leer",
		"base.ui.modal.blueprint_bounds_invalid": "Bauplan-Grenzen sind ungültig",
		"base.ui.modal.lot_corner_cleared": "Grundstücksecke gelöscht",
		"base.ui.modal.lot_mode_help": "Grundstücksmodus: zwei Ecken anklicken · 1/2/3 Zone · Esc bricht ab",
		"base.ui.modal.lot_zone": "Grundstückszone: {zone}",
		"base.ui.modal.lot_corner": "Grundstücksecke ({x}, {z}) · gegenüberliegende Ecke anklicken",
		"base.ui.modal.lot_min_size": "Grundstück braucht mindestens 4 × 4 m",
		"base.ui.modal.lot_rejected": "Grundstück abgelehnt: {code}",
		"base.ui.modal.starter_catalog_failed": "Startkatalog fehlgeschlagen: {code}",
		"base.ui.modal.starter_none": "Keine Startgebäude in diesem Zeitalter",
		"base.ui.modal.starter_failed": "Startgebäude fehlgeschlagen: {code}",
		"base.ui.modal.starter_no_path": "Startgebäude hat keinen Paketpfad",
		"base.ui.modal.starter_package_rejected": "Startpaket abgelehnt",
		"base.ui.modal.starter_selected": "Startgebäude: {name} ({index}/{total})",
		"base.ui.modal.industry_removed": "Industrie entfernt",
		"base.ui.modal.industry_failed": "Industrie fehlgeschlagen: {code}",
		"base.ui.modal.industry_selected": "Industrie: {kind}",
		"base.ui.modal.service_removed": "Bürgerdienst entfernt",
		"base.ui.modal.service_failed": "Bürgerdienst fehlgeschlagen: {code}",
		"base.ui.modal.service_selected": "Bürgerdienst: {kind}",
		"base.ui.modal.utility_failed": "Versorgung fehlgeschlagen: {code}",
		"base.ui.modal.utility_water": "Versorgung: Wasser",
		"base.ui.modal.utility_water_power": "Versorgung: Wasser + Strom",
		"base.ui.modal.utility_removed": "Versorgung entfernt",
		"base.ui.modal.tax_failed": "Steueränderung fehlgeschlagen: {code}",
		"base.ui.modal.tax_policy": "Steuerpolitik: {name}",
		"base.ui.modal.loan_rejected": "Kredit abgelehnt: {code}",
		"base.ui.modal.loan_taken": "Geliehen {amount} · Schulden {debt}",
		"base.ui.modal.settlement_rejected": "Siedlung abgelehnt: {code}",
		"base.ui.modal.settlement_founded": "{name} gegründet",
		"base.ui.modal.settlements_cleared": "Siedlungen gelöscht",
		"base.ui.modal.architect_view": "Schreibgeschützte Architektenansicht an der Tür · M kehrt zum Bürgermeistermodus zurück · Voxelbearbeitung nutzt den Workshop-Editor",
		"base.ui.modal.no_terrain": "Kein Gelände am Ziel",
		"base.ui.modal.terrain_edit_failed": "Geländebearbeitung fehlgeschlagen: {code}",
		"base.ui.modal.terrain_edit": "Gelände {height} m bei ({x}, {z})",
		"base.ui.modal.road_mode_help": "Straßenmodus: Start und Ende anklicken · 8 m breit · Esc bricht ab",
		"base.ui.modal.road_start": "Straßenstart ({x}, {z}) · Ende anklicken",
		"base.ui.modal.road_zero_length": "Straße braucht eine Länge ungleich null",
		"base.ui.modal.road_added": "Straße {length} m bei ({x1}, {z1})..({x2}, {z2})",
		"base.ui.modal.road_rejected": "Straße abgelehnt: {code}",
		"base.ui.modal.research_none": "Forschung: noch nichts bezahlbar",
		"base.ui.modal.researched": "{name} erforscht",
		"base.ui.modal.research_failed": "Forschung fehlgeschlagen: {error}",

		"base.ui.help.move": "WASD: schwenken · Q/E: drehen · Mausrad: zoomen · R: drehen · X: anheben · Z: absenken · N: Siedlung gründen",
		"base.ui.help.edit": "LMB: platzieren · RMB: auswählen · Enter: ausgewähltes Gebäude betreten",
		"base.ui.help.tools": "C: Crew · I: Industrie · U: Versorgung · K: Dienste · B: Startpaket · T: Steuern · L: Kredit · Y: Forschung · F1: Dashboard · F2: Bürger · {follow} · F4: Materialisierung · F6: Stadtteilfokus · F7: Heatmap · {clock} · V: +10k · F5: speichern · F9: laden",
		"base.ui.help.clock": "F8: Uhr",
		"base.ui.help.architect": "Ego-Ansicht an der ausgewählten Tür · M / Esc kehrt zum Bürgermeistermodus zurück",

		# Steuerungsübersicht (docs/94 §23). Tasten entsprechen den Weltbelegungen.
		"base.ui.controls.title": "Steuerung",
		"base.ui.controls.a11y.title": "Steuerungsübersicht",
		"base.ui.controls.a11y.group": "Steuerungsgruppe",
		"base.ui.controls.a11y.keys": "Tasten: {keys}",
		"base.ui.controls.a11y.hint": "Mit den Pfeiltasten oder Bild auf und Bild ab scrollen. Escape schließt die Übersicht.",
		"base.ui.controls.hint": "Pfeil hoch/runter oder Bild auf/ab: scrollen · Esc: schließen",
		"base.ui.controls.group.movement": "Bewegung",
		"base.ui.controls.group.build": "Bauen",
		"base.ui.controls.group.simulation": "Simulation",
		"base.ui.controls.group.system": "System",
		"base.ui.controls.row.move": "Kamera schwenken · Umschalt hält sie schneller",
		"base.ui.controls.row.rotate": "Ansicht drehen",
		"base.ui.controls.row.zoom": "Hinein- und herauszoomen",
		"base.ui.controls.row.look": "In der Architektenansicht umsehen",
		"base.ui.controls.row.select": "Ein Gebäude auswählen",
		"base.ui.controls.row.architect": "Ausgewähltes Gebäude betreten (Architektenansicht)",
		"base.ui.controls.row.back": "Zurück: Modus oder Panel verlassen oder Pause öffnen",
		"base.ui.controls.row.road": "Straßenmodus",
		"base.ui.controls.row.lot": "Grundstücksmodus",
		"base.ui.controls.row.rotate_blueprint": "Bauplan drehen",
		"base.ui.controls.row.trades": "Industrie, Versorgung und Dienste wechseln",
		"base.ui.controls.row.zone": "Grundstückszone wählen",
		"base.ui.controls.row.dashboard": "Stadt-Dashboard",
		"base.ui.controls.row.citizens": "Bürgerpanel",
		"base.ui.controls.row.views": "Folgen, Stadtteilfokus, Heatmap, Bauuhr",
		"base.ui.controls.row.found": "Siedlung gründen",
		"base.ui.controls.row.save": "Speichern und laden",
		"base.ui.controls.row.settlements": "Siedlungsbildschirm",
		"base.ui.controls.row.help": "Diese Steuerungsübersicht öffnen",
		"base.ui.controls.row.mayor": "Zurück zur Bürgermeisteransicht",

		# Dashboard-Hülle.
		"base.ui.dashboard.title": "Stadt-Dashboard",
		"base.ui.dashboard.close_hint": "F1 oder Esc zum Schließen",
		"base.ui.dashboard.policy_hint": "P: anlegen · Umschalt+P: entfernen · J: Bau · [ ]: Steuer · , .: Förderung",
		"base.ui.dashboard.section.population": "Bevölkerung",
		"base.ui.dashboard.section.district": "Stadtteil",
		"base.ui.dashboard.section.settlements": "Siedlungen",
		"base.ui.dashboard.section.age": "Zeitalter",
		"base.ui.dashboard.section.research": "Forschung",
		"base.ui.dashboard.section.tutorial": "Tutorial",
		"base.ui.dashboard.section.work": "Arbeit",
		"base.ui.dashboard.section.wellbeing": "Wohlergehen",
		"base.ui.dashboard.section.utilities": "Versorgung",
		"base.ui.dashboard.section.civic": "Bürgerdienste",
		"base.ui.dashboard.section.treasury": "Staatskasse",
		"base.ui.dashboard.section.industry": "Industrie",
		"base.ui.dashboard.section.roads": "Straßen",
		"base.ui.dashboard.section.construction": "Bau",
		"base.ui.dashboard.section.policies": "Richtlinien",
		"base.ui.dashboard.section.advisor": "Berater",

		# Abschnitt Nachfrage und Kapazität.
		"base.ui.demand.title": "Nachfrage & Kapazität",
		"base.ui.demand.row.housing": "Wohnraum",
		"base.ui.demand.row.jobs": "Arbeitsplätze",
		"base.ui.demand.row.utilities": "Versorgung",
		"base.ui.demand.status.short": "Knapp",
		"base.ui.demand.status.balanced": "Ausgeglichen",
		"base.ui.demand.status.over": "Überkapazität",
		"base.ui.demand.housing.line": "{demand} Bewohner / {capacity} Wohnungen · {gap}",
		"base.ui.demand.housing.short": "{gap} zu wenig",
		"base.ui.demand.housing.none_vacant": "keine Leerstände",
		"base.ui.demand.housing.vacant": "{gap} frei",
		"base.ui.demand.jobs.line": "{filled} besetzt / {capacity} Arbeitsplätze · {vacant} frei · {unemployed} arbeitslos",
		"base.ui.demand.utilities.line": "{segments}",
		"base.ui.demand.unit_short.housing": "Bewohner vs. Wohnungen",
		"base.ui.demand.unit_short.jobs": "Erwerbstätige vs. Stellen",
		"base.ui.demand.unit_short.utilities": "Bedarf vs. Kapazität",
		"base.ui.demand.utilities.water": "Wasser {demand} / {capacity} · {headroom} · {served}% versorgt",
		"base.ui.demand.utilities.power": "Strom {demand} / {capacity} · {headroom} · {served}% versorgt",
		"base.ui.demand.headroom.spare": "{value} Reserve",
		"base.ui.demand.headroom.short": "{value} zu wenig",
		"base.ui.demand.a11y.name": "Nachfrage und Kapazität",
		"base.ui.demand.a11y.housing": "Wohnraumnachfrage",
		"base.ui.demand.a11y.jobs": "Arbeitsplatznachfrage",
		"base.ui.demand.a11y.utilities": "Versorgungskapazität",
		"base.ui.demand.a11y.row_name": "{label}: {status}",
		"base.ui.demand.a11y.row": "{label}: {status}. {unit} {detail}",
		"base.ui.demand.a11y.row_unavailable": "{label}: nicht verfügbar. {unit}",
		"base.ui.demand.unit.housing": "Einheit: Bewohner, die eine Wohnung brauchen, gegenüber fertigen Wohnplätzen.",
		"base.ui.demand.unit.jobs": "Einheit: Arbeitssuchende gegenüber fertigen Arbeitsplätzen.",
		"base.ui.demand.unit.utilities": "Einheit: Bedarfseinheiten gegenüber installierter Kapazität; Reserve ist Kapazität minus Bedarf.",

		# Dashboard-Körper.
		"base.ui.dashboard.body.population": "{residents} Bewohner · {occupied} / {housing} Wohnraum · {vacant} frei",
		"base.ui.dashboard.body.district": "{residents} Bewohner · {housing} Wohnungen ({vacant} frei)",
		"base.ui.dashboard.body.district_jobs": "{jobs} Arbeitsplätze · {employed} beschäftigt",
		"base.ui.dashboard.body.district_needs": "Zufriedenheit {happiness} · {needs} · Arbeitsweg {commute} m",
		"base.ui.dashboard.body.district_hint": "Im Umkreis von {radius} m um das Kameraziel · nur fertige Gebäude",
		"base.ui.dashboard.body.district_focus": "Stadtteilfokus: ausgewähltes Gebäude",
		"base.ui.dashboard.body.district_focus_hint": "Im Umkreis von {radius} m um das ausgewählte Gebäude · nur fertige Gebäude",
		"base.ui.dashboard.body.district_focus_action_selection": "F6: ausgewähltes Gebäude fokussieren",
		"base.ui.dashboard.body.district_focus_action_camera": "F6: zurück zum Kamera-Fokus",
		"base.ui.dashboard.body.district_unavailable": "Stadtteildaten nicht verfügbar.",
		"base.ui.dashboard.body.settlements_count": "{count} gegründet · ausgewählt: {selected}",
		"base.ui.dashboard.body.settlements_none": "Keine Siedlungen gegründet.",
		"base.ui.dashboard.body.settlements_unavailable": "Siedlungsdaten nicht verfügbar.",
		"base.ui.dashboard.body.settlement_none": "keine",
		"base.ui.dashboard.body.settlement_row": "{id}. {name} · {owner} · Zentrum {x}, {z} · Radius {radius} m",
		"base.ui.dashboard.body.settlement_row_selected": "▸ {id}. {name} · {owner} · Zentrum {x}, {z} · Radius {radius} m · ausgewählt",
		"base.ui.dashboard.body.settlement_focus": "Siedlungsfokus: {name}",
		"base.ui.dashboard.body.settlement_focus_hint": "Im Umkreis von {radius} m um das Siedlungszentrum · nur fertige Gebäude",
		"base.ui.dashboard.body.settlement_hint": "Bild auf / Bild ab: Siedlungen wechseln, inklusive keine",
		"base.ui.dashboard.body.settlement_detail_title": "Siedlungsdetail",
		"base.ui.dashboard.body.settlement_detail": "{name} · Eigentümer {owner} · ID {id} · Zentrum {x}, {z} · Radius {radius} m",
		"base.ui.dashboard.body.settlement_detail_district": "Im Umkreis von {radius} m · {residents} Bewohner · {housing} Wohnungen ({vacant} frei)",
		"base.ui.dashboard.body.settlement_detail_jobs": "{jobs} Arbeitsplätze · {employed} beschäftigt · {unemployed} arbeitslos",
		"base.ui.dashboard.body.settlement_detail_buildings": "{completed} fertige Gebäude · {sites} Baustellen",
		"base.ui.dashboard.body.settlement_detail_policy": "Richtlinie am Zentrum: {name} · Steuer ×{tax} · Förderung {funding}",
		"base.ui.dashboard.body.settlement_detail_policy_none": "Keine Richtlinie am Siedlungszentrum.",
		"base.ui.dashboard.body.settlement_members_more": "+{count} weitere Mitglieder",
		"base.ui.dashboard.body.policies_count": "Registrierte Richtlinien: {count}",
		"base.ui.dashboard.body.policy": "{name} · Steuer ×{tax} · Förderung {funding}",
		"base.ui.dashboard.body.policy_construction_allowed": "Bau erlaubt",
		"base.ui.dashboard.body.policy_construction_blocked": "Bau gesperrt",
		"base.ui.dashboard.body.policy_allowlist": "Positivliste: {count}",
		"base.ui.dashboard.body.policy_none": "Keine Richtlinie deckt diesen Punkt ab.",
		"base.ui.dashboard.body.policies_unavailable": "Richtliniendaten nicht verfügbar.",
		"base.ui.dashboard.body.citizens_near": "Bürger in der Nähe: {active} aktiv · {detailed} detailliert",
		"base.ui.dashboard.body.age_final": "{age} · letztes Zeitalter",
		"base.ui.dashboard.body.age_next": "{age} · als Nächstes {next} bei {threshold} ({progress} %)",
		"base.ui.dashboard.body.research": "{points} Punkte · +{rate}/Tag · {completed} / {total} Technologien",
		"base.ui.dashboard.body.tutorial_complete": "{completed} / {total} abgeschlossen",
		"base.ui.dashboard.body.tutorial_next": "{completed} / {total} · als Nächstes: {title}",
		"base.ui.dashboard.body.work": "{filled} / {jobs} Arbeitsplätze besetzt · {unemployed} arbeitslos · Arbeitsweg {commute} m",
		"base.ui.dashboard.body.happiness": "Zufriedenheit {value}",
		"base.ui.dashboard.body.needs": "Bedarf {needs}",
		"base.ui.dashboard.body.needs_values": "Essen {food}% · Wasser {water}% · Ruhe {rest}%",
		"base.ui.dashboard.body.utilities_closed": "Nahrung — · Wasser — · Strom —",
		"base.ui.dashboard.body.utilities": "Nahrung {food}% · Wasser {water}% · Strom {power}%",
		"base.ui.dashboard.body.civic_closed": "Schule — · Klinik — · Feuerwehr — · Polizei —",
		"base.ui.dashboard.body.civic": "Schule {school}% · Klinik {clinic}% · Feuerwehr {fire}% · Polizei {police}% · +{research} Forschung/Tag",
		"base.ui.dashboard.body.treasury_closed": "geschlossen",
		"base.ui.dashboard.body.treasury": "{balance} Saldo · {net}/Tag · Schulden {debt}",
		"base.ui.dashboard.body.treasury_bankrupt": "BANKROTT · {treasury}",
		"base.ui.dashboard.body.industry": "Holz {wood} · Nahrung {food} · Felle {hides}",
		"base.ui.dashboard.body.roads_closed": "kein Straßenspeicher",
		"base.ui.dashboard.body.roads": "{nodes} Knoten · {edges} Kanten · {length} m · {components} Komponenten",
		"base.ui.dashboard.body.construction": "{active} aktiv · {stalled} stockend · {completed} fertiggestellt",
		"base.ui.dashboard.body.no_advice": "Keine Ratschläge verfügbar.",
		"base.ui.dashboard.body.advisor_fallback": "Berater",

		# Siedlungssteuerung (Umschalt+T). Nur der Satz ist übersetzt;
		# Bridge-Fehlercodes, IDs und Prüfsummen bleiben unveränderte Parameter.
		"base.ui.dashboard.settlement_tax.projection": "Voraussichtlicher lokaler Multiplikator: x{multiplier} (Vorschau, D-039 vorgeschlagen)",
		"base.ui.dashboard.settlement_tax.success": "Siedlungssteuer: {rate} % · Prüfsumme {checksum}",
		"base.ui.dashboard.settlement_tax.unowned": "Siedlung ohne Eigentümer (settlement.unowned)",
		"base.ui.dashboard.settlement_tax.failed": "{code}: {message}",

		# Siedlungsbeanspruchung (Umschalt+C). Nur der Satz ist übersetzt;
		# Bridge-Fehlercodes, IDs, Spieler-IDs und Prüfsummen bleiben Parameter.
		"base.ui.dashboard.settlement_claim.success": "Siedlung #{id} als Spieler #{player} beansprucht · Prüfsumme {checksum}",
		"base.ui.dashboard.settlement_claim.already_owned": "Siedlung #{id} gehört bereits Spieler #{player}",
		"base.ui.dashboard.settlement_claim.failed": "{code}: {message}",
		"base.ui.dashboard.settlement_claim.register_failed": "Spielerregistrierung fehlgeschlagen: {code}: {message}",

		# Siedlungsübertragung (Umschalt+Y). Nur der Satz ist übersetzt;
		# Bridge-Fehlercodes, IDs, Spieler-IDs und Revisionen bleiben Parameter.
		"base.ui.dashboard.settlement_transfer.success": "Siedlung #{id} übertragen: Spieler #{from} → Spieler #{to} · Revision {revision}",
		"base.ui.dashboard.settlement_transfer.failed": "{code}: {message}",
		"base.ui.dashboard.settlement_transfer.unowned": "Siedlung #{id} hat keinen Eigentümer; vor der Übertragung beanspruchen",
		"base.ui.dashboard.settlement_transfer.no_recipient": "Kein lokaler Empfänger für Siedlung #{id}",

		# Siedlungsfreigabe (Umschalt+X, zwei Tastenanschläge). Nur der Satz
		# ist übersetzt; Bridge-Codes/IDs/Revisionen bleiben Parameter.
		"base.ui.dashboard.settlement_release.armed": "Umschalt+X erneut drücken, um Siedlung #{id} freizugeben",
		"base.ui.dashboard.settlement_release.success": "Siedlung #{id} freigegeben · Revision {revision}",
		"base.ui.dashboard.settlement_release.unowned": "Siedlung #{id} hat keinen Eigentümer; nichts freizugeben",
		"base.ui.dashboard.settlement_release.unavailable": "Siedlung #{id} ist nicht mehr verfügbar",
		"base.ui.dashboard.settlement_release.failed": "{code}: {message}",

		# Umbenennungs-Overlay (Umschalt+R). Nur die Sätze sind übersetzt;
		# Codes, Namen, IDs, Revisionen und Prüfsummen bleiben Parameter.
		"base.ui.dashboard.settlement_rename.title": "{name} umbenennen",
		"base.ui.dashboard.settlement_rename.hint": "Eingabetaste benennt um · Esc bricht ab",
		"base.ui.dashboard.settlement_rename.empty": "Ein Siedlungsname darf nicht leer sein.",
		"base.ui.dashboard.settlement_rename.unchanged": "Das ist bereits der Name der Siedlung.",
		"base.ui.dashboard.settlement_rename.success": "Siedlung #{id} umbenannt · Revision {revision} · Prüfsumme {checksum}",
		"base.ui.dashboard.settlement_rename.rejected": "{code}: {message}",

		# Mitgliederblock und -steuerung (Umschalt+I/Umschalt+M/Umschalt+Entf).
		# Rollen und Berechtigungen sind übersetzt; IDs, Codes und Revisionen
		# bleiben unveränderte Parameter.
		"base.ui.dashboard.settlement_members.unowned": "Mitglieder — · Revision {revision}",
		"base.ui.dashboard.settlement_members.unowned_action": "Siedlung #{id} hat keinen Eigentümer; vor der Mitgliederverwaltung beanspruchen",
		"base.ui.dashboard.settlement_members.summary": "Eigentümer #{owner} · {count} Mitglieder · Revision {revision} · Steuer {tax} %",
		"base.ui.dashboard.settlement_members.summary_named": "Eigentümer #{owner} {name} · {count} Mitglieder · Revision {revision} · Steuer {tax} %",
		"base.ui.dashboard.settlement_members.empty": "Noch keine Mitglieder.",
		"base.ui.dashboard.settlement_members.row": "#{id} {role} · {permissions}",
		"base.ui.dashboard.settlement_members.row_named": "#{id} {name} · {role} · {permissions}",
		"base.ui.dashboard.settlement_members.no_permissions": "keine Berechtigungen",
		"base.ui.dashboard.settlement_members.permission.build": "bauen",
		"base.ui.dashboard.settlement_members.permission.manage": "verwalten",
		"base.ui.dashboard.settlement_members.permission.tax": "Steuern",
		"base.ui.dashboard.settlement_members.permission.members": "Mitglieder",
		"base.ui.dashboard.settlement_members.hint_invite": "Umschalt+I: nächsten lokalen Spieler als Mitglied einladen",
		"base.ui.dashboard.settlement_members.hint_role": "Umschalt+M: Rolle des niedrigsten Mitglieds wechseln",
		"base.ui.dashboard.settlement_members.hint_remove": "Umschalt+Entf zweimal: niedrigstes Mitglied entfernen",
		"base.ui.dashboard.settlement_members.no_eligible": "Kein nicht gelisteter lokaler Spieler zum Einladen verfügbar.",
		"base.ui.dashboard.settlement_members.no_member": "Siedlung #{id} hat kein Nicht-Eigentümer-Mitglied zum Ändern.",
		"base.ui.dashboard.settlement_members.remove_armed": "Umschalt+Entf erneut drücken, um Spieler #{player} zu entfernen",
		"base.ui.dashboard.settlement_members.remove_armed_named": "Umschalt+Entf erneut drücken, um Spieler #{player} {name} zu entfernen",
		"base.ui.dashboard.settlement_members.invite_success": "Spieler #{player} als {role} eingeladen · Revision {revision}",
		"base.ui.dashboard.settlement_members.invite_success_named": "Spieler #{player} {name} als {role} eingeladen · Revision {revision}",
		"base.ui.dashboard.settlement_members.role_success": "Spieler #{player} ist jetzt {role} · Revision {revision}",
		"base.ui.dashboard.settlement_members.role_success_named": "Spieler #{player} {name} ist jetzt {role} · Revision {revision}",
		"base.ui.dashboard.settlement_members.remove_success": "Spieler #{player} entfernt · Revision {revision}",
		"base.ui.dashboard.settlement_members.remove_success_named": "Spieler #{player} {name} entfernt · Revision {revision}",
		"base.ui.dashboard.settlement_members.failed": "{code}: {message}",
		"base.ui.dashboard.settlement_members.register_failed": "Spielerregistrierung fehlgeschlagen: {code}: {message}",

		# Kompakte Richtlinienbearbeitung im Dashboard. Fehlercodes, IDs und
		# Richtliniennamen bleiben unveränderte Parameter.
		"base.ui.policies.created": "Richtlinie {id} angelegt: {name}",
		"base.ui.policies.updated": "Richtlinie {id} aktualisiert",
		"base.ui.policies.removed": "Richtlinie {id} entfernt",
		"base.ui.policies.no_target": "Keine Richtlinie deckt das Stadtteilzentrum ab. P legt eine an.",
		"base.ui.policies.failed": "Richtlinienänderung fehlgeschlagen: {code}",

		# Beratertitel, nach dem stabilen Code aus `core_city::advisor`.
		# Ein Titel pro Code; der Rust-Detailtext bleibt vorerst englisch.
		"base.advisor.city.bankrupt.title": "Staatskasse bankrott",
		"base.advisor.city.food_shortage.title": "Nahrungsmangel",
		"base.advisor.city.water_shortage.title": "Wassermangel",
		"base.advisor.city.power_shortage.title": "Strommangel",
		"base.advisor.city.school_shortage.title": "Schulmangel",
		"base.advisor.city.clinic_shortage.title": "Klinikmangel",
		"base.advisor.city.fire_shortage.title": "Feuerwehr unterversorgt",
		"base.advisor.city.police_shortage.title": "Polizei unterversorgt",
		"base.advisor.city.unemployment.title": "Arbeitslosigkeit",
		"base.advisor.city.vacant_homes.title": "Leerstehende Wohnungen",
		"base.advisor.city.unhappy.title": "Unzufriedene Bewohner",
		"base.advisor.city.long_commutes.title": "Lange Arbeitswege",
		"base.advisor.city.no_residents.title": "Noch keine Bewohner",
		"base.advisor.city.budget_deficit.title": "Haushaltsdefizit",
		"base.advisor.city.debt.title": "Offene Kredite",
		"base.advisor.city.traffic_disconnected.title": "Straßennetz getrennt",
		"base.advisor.city.no_roads.title": "Keine Straßen",
		"base.advisor.city.construction_stalled.title": "Bau stockt",
		"base.advisor.city.construction_active.title": "Bau läuft",
		"base.advisor.city.healthy.title": "Stadt ist gesund",
		"base.advisor.city.services_healthy.title": "Dienste sind gesund",
		"base.advisor.city.quiet.title": "Keine dringenden Probleme",

		"base.advisor.city.bankrupt.detail": "Platzieren und Leihen sind blockiert. Erhöhe Steuern oder zahle Schulden ab.",
		"base.advisor.city.budget_deficit.detail": "Die Stadt verliert {net} pro Tag.",
		"base.advisor.city.clinic_shortage.detail": "Die Klinikversorgung liegt bei {supply}.",
		"base.advisor.city.construction_active.detail": "{active} Baustellen sind aktiv.",
		"base.advisor.city.construction_stalled.detail": "{stalled} Baustellen stehen still.",
		"base.advisor.city.debt.detail": "Die Restschuld beträgt {debt}.",
		"base.advisor.city.fire_shortage.detail": "Die Feuerwehrversorgung liegt bei {supply}.",
		"base.advisor.city.food_shortage.detail": "Die Nahrungsversorgung liegt bei {supply}.",
		"base.advisor.city.healthy.detail": "Bedürfnisse, Dienste, Beschäftigung und Cashflow sind in gutem Zustand.",
		"base.advisor.city.long_commutes.detail": "Der durchschnittliche Arbeitsweg beträgt {commute} m.",
		"base.advisor.city.no_residents.detail": "{housing} Wohneinheiten stehen leer.",
		"base.advisor.city.no_roads.detail": "{population} Bewohner pendeln ohne Straßennetz.",
		"base.advisor.city.police_shortage.detail": "Die Polizeiversorgung liegt bei {supply}.",
		"base.advisor.city.power_shortage.detail": "Die Stromversorgung liegt bei {supply}.",
		"base.advisor.city.quiet.detail": "Platziere eine Blaupause oder lasse die Simulation laufen.",
		"base.advisor.city.school_shortage.detail": "Die Schulversorgung liegt bei {supply}.",
		"base.advisor.city.services_healthy.detail": "Nahrung, Wasser, Strom und Bürgerdienste decken den Bedarf.",
		"base.advisor.city.traffic_disconnected.detail": "Das Straßennetz hat {components} Komponenten.",
		"base.advisor.city.unemployment.detail": "{unemployed} Bewohner sind arbeitslos; Beschäftigung {employment}.",
		"base.advisor.city.unhappy.detail": "Die Zufriedenheit liegt bei {happiness}.",
		"base.advisor.city.vacant_homes.detail": "{vacancies} von {housing} Häusern stehen leer.",
		"base.advisor.city.water_shortage.detail": "Die Wasserversorgung liegt bei {supply}.",


		# Folgekamera.
		"base.ui.citizen.follow_hint": "F3 folgt dem ausgewählten Zuhause · Esc beendet",
		"base.ui.citizen.following": "Folgt Zuhause #{id} · Esc beendet",
		"base.ui.citizen.follow_started": "Folgt Zuhause #{id} · F3 oder Esc beendet",
		"base.ui.citizen.follow_stopped": "Folgen beendet",
		"base.ui.citizen.follow_select_first": "Zuerst ein fertiges Haus auswählen (Rechtsklick)",
		"base.ui.help.follow": "F3: Zuhause folgen",

		# Eigenständiger Siedlungsbesitz-Editor (Entwicklerszene). Siedlungsnamen,
		# IDs, Rollenstrings und Bridge-Fehlercodes bleiben unverändert.
		"base.ui.settlement_editor.title": "Editor für Siedlungsbesitz",
		"base.ui.settlement_editor.subtitle": "Entwickler-Bridge-Tool (docs/48 §2.2). Nur im Speicher.",
		"base.ui.settlement_editor.seed": "Seed {seed}",
		"base.ui.settlement_editor.button.fixture": "Fixture",
		"base.ui.settlement_editor.button.refresh": "Aktualisieren",
		"base.ui.settlement_editor.button.new_session": "Neue Sitzung (N)",
		"base.ui.settlement_editor.state": "Seed {seed} · {count} Siedlungen · Prüfsumme {checksum}",
		"base.ui.settlement_editor.selected_record": "Ausgewählter Datensatz",
		"base.ui.settlement_editor.no_selection": "Keine Siedlung ausgewählt",
		"base.ui.settlement_editor.detail_empty": "Keine Siedlung ausgewählt.\nZeile wählen zum Prüfen.",
		"base.ui.settlement_editor.form.selected": "Ausgewählt #{id}",
		"base.ui.settlement_editor.label.name": "Name",
		"base.ui.settlement_editor.label.center_x": "Zentrum X",
		"base.ui.settlement_editor.label.center_z": "Zentrum Z",
		"base.ui.settlement_editor.label.radius_m": "Radius m",
		"base.ui.settlement_editor.label.player_id": "Spieler-ID",
		"base.ui.settlement_editor.label.role": "Rolle",
		"base.ui.settlement_editor.label.tax_percent": "Steuer %",
		"base.ui.settlement_editor.action.found": "Gründen",
		"base.ui.settlement_editor.action.claim": "Beanspruchen",
		"base.ui.settlement_editor.action.rename": "Umbenennen",
		"base.ui.settlement_editor.action.transfer": "Übertragen",
		"base.ui.settlement_editor.action.invite": "Einladen",
		"base.ui.settlement_editor.action.set_role": "Rolle setzen",
		"base.ui.settlement_editor.action.remove_member": "Mitglied entfernen",
		"base.ui.settlement_editor.action.set_tax": "Steuer setzen",
		"base.ui.settlement_editor.action.list": "Liste",
		"base.ui.settlement_editor.note": "Beanspruchen braucht eine Spieler-ID. Andere Aktionen nutzen den Eigentümer.",
		"base.ui.settlement_editor.ready": "Bereit.",
		"base.ui.settlement_editor.help": "1–9 · F gründ · C claim · R name · T move\nI lad · P rolle · X weg · M steuer · N neu",
		"base.ui.settlement_editor.footer": "Nur lokale Bridge · kontaktiert nie einen Server · Fehler brechen das Werkzeug nie ab.",
		"base.ui.settlement_editor.message.new_session": "Neue leere Siedlungssitzung für Seed {seed}.",
		"base.ui.settlement_editor.message.refreshed": "Liste aktualisiert.",
		"base.ui.settlement_editor.message.ok": "{context}: ok",
		"base.ui.settlement_editor.message.failed": "{context} fehlgeschlagen: {code} ({message})",
		"base.ui.settlement_editor.message.no_core": "{context} fehlgeschlagen: no_core (Bridge nicht geladen)",
		"base.ui.settlement_editor.message.missing": "{context} fehlgeschlagen: settlement.unknown (kein Datensatz #{id})",
		"base.ui.settlement_editor.message.no_selection": "{context} fehlgeschlagen: no_selection (zuerst eine Siedlung auswählen)",
		"base.ui.settlement_editor.row": "#{id}  {name}  ·  {owner}  ·  Rev. {revision}  ·  Steuer {tax} %  ·  Mitglieder {members}",
		"base.ui.settlement_editor.detail.identity": "ID {id} · besessen {owned} · Eigentümer-ID {owner} · Eigentümerbezeichnung {label}",
		"base.ui.settlement_editor.detail.center": "Zentrum {center} · Radius {radius} m · Steuer {tax} %",
		"base.ui.settlement_editor.detail.revision": "Mitgliedschaftsrevision {revision} · Prüfsumme {checksum}",
		"base.ui.settlement_editor.detail.members": "Mitglieder: {members}",
		"base.ui.settlement_editor.owner.unowned": "ohne Eigentümer",
		"base.ui.settlement_editor.members.none": "keine",
		"base.ui.settlement_editor.owned.yes": "ja",
		"base.ui.settlement_editor.owned.no": "nein",
		"base.ui.settlement_editor.a11y.title_description": "Lokales Bridge-Werkzeug für Siedlungsbesitz und Mitgliedschaft. Nur im Speicher.",
		"base.ui.settlement_editor.a11y.subtitle": "Entwickler-Bridge-Tool, nur im Speicher.",
		"base.ui.settlement_editor.a11y.list": "Siedlungsliste",
		"base.ui.settlement_editor.a11y.list_description": "Keine Siedlung ausgewählt.",
		"base.ui.settlement_editor.a11y.list_selected": "Ausgewählt {row}",
		"base.ui.settlement_editor.a11y.detail_title": "Ausgewählte Siedlung",
		"base.ui.settlement_editor.a11y.detail": "Siedlungsdetails und Mitgliedschaftsrevision",
		"base.ui.settlement_editor.a11y.detail_empty": "Keine Siedlung ausgewählt. Zeile wählen zum Prüfen.",
		"base.ui.settlement_editor.a11y.state": "Editorstatus",
		"base.ui.settlement_editor.a11y.roster": "Registrierte Spieler",
		"base.ui.settlement_editor.a11y.roster_empty": "Keine Spieler registriert.",
		"base.ui.settlement_editor.a11y.target": "Ziel für Einladung und Übertragung",
		"base.ui.settlement_editor.a11y.page": "Siedlungsseiten",
		"base.ui.settlement_editor.a11y.page_idle": "Eine Seite.",
		"base.ui.settlement_editor.a11y.paging_prev": "Vorherige Seite",
		"base.ui.settlement_editor.a11y.paging_prev_hint": "Die vorherige Seite der Siedlungen zeigen.",
		"base.ui.settlement_editor.a11y.paging_next": "Nächste Seite",
		"base.ui.settlement_editor.a11y.paging_next_hint": "Die nächste Seite der Siedlungen zeigen.",
		"base.ui.settlement_editor.a11y.form_title": "Siedlungsformular",
		"base.ui.settlement_editor.a11y.form_description": "Die ausgewählte Siedlung bearbeiten oder eine neue anlegen.",
		"base.ui.settlement_editor.a11y.field_name": "Siedlungsname",
		"base.ui.settlement_editor.a11y.field_center_x": "Zentrum-X-Koordinate",
		"base.ui.settlement_editor.a11y.field_center_z": "Zentrum-Z-Koordinate",
		"base.ui.settlement_editor.a11y.field_radius": "Siedlungsradius in Metern",
		"base.ui.settlement_editor.a11y.field_player": "Spieler-ID",
		"base.ui.settlement_editor.a11y.field_role": "Mitgliedsrolle",
		"base.ui.settlement_editor.a11y.field_tax": "Steuersatz in Prozent",
		"base.ui.settlement_editor.a11y.field_hint": "Formularfeld für Bridge-Mutationen.",
		"base.ui.settlement_editor.a11y.action_hint": "{action} gilt für die ausgewählte Siedlung.",
		"base.ui.settlement_editor.a11y.message": "Editormeldungen und Fehler",
		"base.ui.settlement_editor.a11y.message_idle": "Keine Meldung.",
		"base.ui.settlement_editor.a11y.help": "Tastaturhilfe",
		"base.ui.settlement_editor.a11y.device": "Eingabehilfe",
		"base.ui.settlement_editor.a11y.footer": "Editorfußzeile",
		"base.ui.settlement_editor.a11y.release_title": "Siedlung freigeben",
		"base.ui.settlement_editor.a11y.release_body": "Freigabebestätigung für Siedlung #{id}.",
		"base.ui.settlement_editor.a11y.release_error": "Freigabefehler",
		"base.ui.settlement_editor.a11y.release_no_error": "Kein Freigabefehler.",
		"base.ui.settlement_editor.a11y.release_cancel_hint": "Dialog schließen, ohne freizugeben.",
		"base.ui.settlement_editor.a11y.release_confirm_hint": "Eigentümer und alle Mitglieder entfernen.",
		"base.ui.settlement_editor.a11y.release_hint": "Abbrechen oder Freigeben wählen.",
		"base.ui.settlement_editor.button.prev_page": "Vorherige Seite",
		"base.ui.settlement_editor.button.next_page": "Nächste Seite",
		"base.ui.settlement_editor.button.release": "Freigeben",
		"base.ui.settlement_editor.button.register_player": "Spieler registrieren",
		"base.ui.settlement_editor.button.next_target": "Nächstes Ziel",
		"base.ui.settlement_editor.release.title": "Siedlung #{id} freigeben",
		"base.ui.settlement_editor.release.body": "Dies entfernt Eigentümer und alle Mitglieder. Die Freigabe kann nicht rückgängig gemacht werden.",
		"base.ui.settlement_editor.release.cancel": "Abbrechen",
		"base.ui.settlement_editor.release.failed": "Freigabe fehlgeschlagen: {code} ({message})",
		"base.ui.settlement_editor.release.canceled": "Freigabe abgebrochen.",
		"base.ui.settlement_editor.gamepad.keyboard": "Tastatur: Pfeile bewegen · Enter bestätigen · Esc abbrechen · BildAuf/BildAb blättern",
		"base.ui.settlement_editor.gamepad.pad": "Gamepad: Steuerkreuz/Stick bewegen · A bestätigen · B abbrechen",

		# Startmenü (docs/86).
		"base.ui.menu.title": "Townsmith",
		"base.ui.menu.subtitle": "Voxel-Städtebau · Vorproduktions-Hülle",
		"base.ui.menu.new_city": "Neue Stadt",
		"base.ui.menu.blueprints": "Blaupausen",
		"base.ui.menu.resume": "Stadt fortsetzen",
		"base.ui.menu.recover": "Sicherung wiederherstellen",
		"base.ui.menu.hint.recover": "Slot {slot} aus der Sicherung vom {date} wiederherstellen.",
		"base.ui.menu.recover.title": "Sicherung wiederherstellen?",
		"base.ui.menu.recover.body": "Den unlesbaren Spielstand in Slot {slot} durch die Sicherung vom {date} ersetzen?",
		"base.ui.menu.recover.confirm": "Wiederherstellen",
		"base.ui.menu.recover.cancel": "Abbrechen",
		"base.ui.menu.blueprint_editor": "Bauplan-Editor",
		"base.ui.menu.terrain_preview": "Geländevorschau",
		"base.ui.menu.multiplayer": "Mehrspieler",
		"base.ui.menu.settings": "Einstellungen",
		"base.ui.menu.quit": "Beenden",
		"base.ui.menu.hint.new_city": "Weltplatzierungs-Vorschau: gestreamtes Gelände, Vorschau, Platzieren.",
		"base.ui.menu.hint.blueprints": "Gespeicherte Blaupausen-Pakete und ihre Vorschaubilder ansehen.",
		"base.ui.menu.hint.resume": "Die gespeicherte Siedlung fortsetzen.",
		"base.ui.menu.hint.resume_saved": "Fortsetzen ab {date}",
		"base.ui.menu.save_corrupt": "Der Spielstand konnte nicht gelesen werden. Starte eine neue Stadt oder repariere die Datei.",
		"base.ui.menu.slots.title": "Spielstand wählen",
		"base.ui.menu.slots.hint": "Wähle einen Spielstand zum Fortsetzen. Leere oder beschädigte Spielstände lassen sich nicht laden.",
		"base.ui.menu.slots.sort": "Sortieren",
		"base.ui.menu.slots.sort.name": "Name",
		"base.ui.menu.slots.sort.population": "Bevölkerung",
		"base.ui.menu.slots.sort.age": "Alter",
		"base.ui.menu.slots.a11y.sort": "Spielstände sortieren",
		"base.ui.menu.slots.a11y.sort_hint": "Spielstände nach Name, Bevölkerung oder Alter ordnen.",
		"base.ui.menu.slots.cancel": "Abbrechen",
		"base.ui.menu.slots.empty": "Leer",
		"base.ui.menu.slots.corrupt": "Beschädigter Spielstand",
		"base.ui.menu.slots.thumb_a11y": "Vorschau der gespeicherten Ansicht",
		"base.ui.menu.slots.row": "Spielstand {slot} — {detail}",
		"base.ui.menu.slots.meta": "Bev. {population} · Tag {day}",
		"base.ui.menu.slots.continue_named": "Fortsetzen \"{name}\" — {date}",
		"base.ui.menu.slots.continue_unnamed": "Fortsetzen — {date}",
		"base.ui.menu.slots.continue_multi": "Fortsetzen — {count} Speicher, neuester {date}",
		"base.ui.menu.slots.summary": "Slots: {used}/{total} · neuester {detail}",
		"base.ui.menu.slots.a11y.summary": "Gespeicherte Slots: {used} von {total}, neuester {detail}",
		"base.ui.menu.slots.rename": "Umbenennen",
		"base.ui.menu.slots.delete": "Löschen",
		"base.ui.menu.slots.duplicate": "Duplizieren",
		"base.ui.menu.slots.repair": "Vorschauen reparieren",
		"base.ui.menu.slots.repair_result": "{count} Vorschauen repariert",
		"base.ui.menu.slots.repair_result_corrupt": "{count} Vorschauen repariert · {corrupt} beschädigte ersetzt",
		"base.ui.menu.slots.repair_clean": "Vorschauen sind aktuell",
		"base.ui.menu.slots.copy_suffix": " (Kopie)",
		"base.ui.menu.slots.copy_status": "Spielstand {source} nach Slot {target} kopiert.",
		"base.ui.menu.slots.copy_full": "Kein freier Slot zum Duplizieren.",
		"base.ui.menu.slots.copy_failed": "Spielstand konnte nicht dupliziert werden.",
		"base.ui.menu.slots.confirm": "Spielstand {slot} löschen?",
		"base.ui.menu.slots.confirm_delete": "Löschen",
		"base.ui.menu.slots.confirm_cancel": "Abbrechen",
		"base.ui.menu.slots.rename_hint": "Spielstandname (max. 24); Enter speichert, Esc bricht ab",
		"base.ui.menu.slots.a11y.row": "Spielstand {slot} laden",
		"base.ui.menu.slots.a11y.rename": "Spielstand {slot} umbenennen",
		"base.ui.menu.slots.a11y.delete": "Spielstand {slot} löschen",
		"base.ui.menu.slots.a11y.duplicate": "Ausgewählten Spielstand duplizieren",
		"base.ui.menu.slots.a11y.duplicate_hint": "Kopiert einen lesbaren Spielstand in den ersten freien Slot; das Original bleibt unverändert",
		"base.ui.menu.slots.a11y.repair": "Spielstandsvorschauen reparieren",
		"base.ui.menu.slots.a11y.repair_hint": "Erzeugt fehlende Vorschauen und ersetzt unlesbare Bilder; Spielstände bleiben unverändert",
		"base.ui.menu.slots.a11y.cancel": "Abbrechen",
		"base.ui.menu.slots.a11y.rename_hint": "Spielstandnamen eingeben; leer löscht ihn; Enter speichert, Esc bricht ab",
		"base.ui.menu.slots.a11y.delete_hint": "Fragt nach Bestätigung und entfernt dann den Spielstand samt Namen",
		"base.ui.menu.slots.a11y.confirm_hint": "Endgültig löschen oder abbrechen",
		"base.ui.campaign.save_corrupt": "Dieser Spielstand ist beschädigt und kann nicht geladen werden.",
		"base.ui.menu.hint.blueprint_editor": "Voxel-Bauplan-Editor.",
		"base.ui.menu.hint.terrain_preview": "Gelände-Streaming-Demo aus Phase 0.",
		"base.ui.menu.hint.multiplayer": "Braucht einen laufenden Server: zuerst townsmith-server --listen PORT starten.",
		"base.ui.menu.hint.settings": "Gesamtlautstärke, Stummschaltung und Fenstermodus.",
		"base.ui.menu.hint.quit": "Beendet das Spiel.",
		"base.ui.menu.settings.title": "Einstellungen",
		"base.ui.menu.settings.body": "Gesamtlautstärke, Stummschaltung und Fenstermodus. Für diese Installation gespeichert.",
		"base.ui.menu.settings.close": "Schließen",
		"base.ui.menu.settings.volume": "Gesamtlautstärke",
		"base.ui.menu.settings.volume_value": "{value} %",
		"base.ui.menu.settings.mute": "Stumm",
		"base.ui.menu.settings.window": "Fenstermodus",
		"base.ui.menu.settings.window.windowed": "Fenster",
		"base.ui.menu.settings.window.fullscreen": "Vollbild",
		"base.ui.menu.settings.window.borderless": "Rahmenlos",
		"base.ui.menu.settings.vsync": "VSync",
		"base.ui.menu.settings.vsync.on": "Ein",
		"base.ui.menu.settings.vsync.off": "Aus",
		"base.ui.menu.settings.fps_cap": "FPS-Begrenzung",
		"base.ui.menu.settings.fps_cap.0": "Unbegrenzt",
		"base.ui.menu.settings.fps_cap.30": "30 FPS",
		"base.ui.menu.settings.fps_cap.60": "60 FPS",
		"base.ui.menu.settings.fps_cap.120": "120 FPS",
		"base.ui.menu.settings.fps_cap.144": "144 FPS",
		"base.ui.menu.settings.fps_cap.240": "240 FPS",
		"base.ui.menu.settings.ui_scale": "UI-Skalierung",
		"base.ui.menu.settings.ui_scale.100": "100 %",
		"base.ui.menu.settings.ui_scale.125": "125 %",
		"base.ui.menu.settings.ui_scale.150": "150 %",
		"base.ui.menu.settings.sensitivity": "Maus-Empfindlichkeit",
		"base.ui.menu.settings.invert_y": "Y invertieren",
		"base.ui.menu.settings.language": "Sprache",
		"base.ui.menu.settings.invert_y.on": "Ein",
		"base.ui.menu.settings.invert_y.off": "Aus",
		"base.ui.menu.settings.movement": "Bewegungstasten",
		"base.ui.menu.settings.movement.wasd": "WASD",
		"base.ui.menu.settings.movement.arrows": "Pfeiltasten",
		"base.ui.menu.settings.movement.custom": "Benutzerdefiniert",
		"base.ui.menu.settings.rebind": "Bewegungstasten belegen",
		"base.ui.menu.settings.capture.forward": "Taste für Vorwärts drücken…",
		"base.ui.menu.settings.capture.back": "Taste für Rückwärts drücken…",
		"base.ui.menu.settings.capture.left": "Taste für Links drücken…",
		"base.ui.menu.settings.capture.right": "Taste für Rechts drücken…",
		"base.ui.menu.settings.capture.hint": "Esc bricht ab.",
		"base.ui.menu.settings.capture.conflict": "Diese Taste wird bereits genutzt.",
		"base.ui.menu.settings.capture.reserved": "Diese Taste ist für Menüs reserviert.",
		"base.ui.menu.settings.capture.canceled": "Belegung abgebrochen.",
		"base.ui.menu.settings.capture.done": "Bewegungstasten aktualisiert.",
		"base.ui.menu.settings.color_mode": "Farbmodus",
		"base.ui.menu.settings.color_mode.off": "Aus",
		"base.ui.menu.settings.color_mode.high_contrast": "Hoher Kontrast",
		"base.ui.menu.settings.color_mode.protanopia": "Protanopie",
		"base.ui.menu.settings.color_mode.deuteranopia": "Deuteranopie",
		"base.ui.menu.settings.color_mode.tritanopia": "Tritanopie",
		"base.ui.menu.settings.autosave": "Automatisch speichern",
		"base.ui.menu.settings.autosave.0": "Aus",
		"base.ui.menu.settings.autosave.30": "30 Sekunden",
		"base.ui.menu.settings.autosave.300": "5 Minuten",
		"base.ui.menu.settings.autosave.900": "15 Minuten",
		"base.ui.menu.settings.reduced_motion": "Bewegung reduzieren",
		"base.ui.menu.settings.reduced_motion.on": "Ein",
		"base.ui.menu.settings.reduced_motion.off": "Aus",
		"base.ui.menu.settings.privacy": "Absturzberichte",
		"base.ui.menu.settings.privacy.off": "Aus",
		"base.ui.menu.settings.privacy.ask": "Fragen",
		"base.ui.menu.settings.privacy.always": "Immer",
		"base.ui.menu.settings.privacy.consent": "Absturzberichte bleiben lokal. Aus: keine. Fragen: nach Absturz. Immer: automatisch. Kein Upload.",
		"base.ui.menu.a11y.vsync_hint": "Schaltet die vertikale Synchronisierung; Ein folgt der Bildwiederholrate",
		"base.ui.menu.a11y.fps_cap_hint": "Begrenzt die Bildrate; Unbegrenzt folgt dem Bildschirm oder VSync",
		"base.ui.menu.a11y.ui_scale_hint": "Skaliert das gesamte Fenster; 100 Prozent ist die Vorgabe",
		"base.ui.menu.a11y.sensitivity_hint": "Maus-Blick-Multiplikator von 0,25 bis 3,0",
		"base.ui.menu.a11y.invert_y_hint": "Dreht den vertikalen Blick um; Aus bleibt normal",
		"base.ui.menu.a11y.language_hint": "Wählt die Oberflächensprache; installierte Pakete erscheinen hier",
		"base.ui.menu.a11y.movement_hint": "Wählt WASD oder Pfeiltasten für die Kamerabewegung",
		"base.ui.menu.a11y.color_mode_hint": "Hoher Kontrast oder eine Farbsehschwäche-Palette für Oberfläche und Editor",
		"base.ui.menu.a11y.autosave_hint": "Wie oft die Welt automatisch speichert; Aus deaktiviert automatische Speicherungen",
		"base.ui.menu.a11y.reduced_motion_hint": "Springt statt zu animieren: Kamera-Easing und Kampagnen-Intro",
		"base.ui.menu.a11y.privacy_hint": "Legt fest, ob Absturzberichte lokal geschrieben werden; nichts wird hochgeladen",
		"base.ui.menu.a11y.privacy_notice": "Einwilligung zu Absturzberichten",
		"base.ui.menu.settings.reset": "Standard wiederherstellen",
		"base.ui.menu.settings.reset_done": "Standard wiederhergestellt. Zum Behalten speichern.",
		"base.ui.menu.settings.save": "Speichern",
		"base.ui.menu.settings.cancel": "Abbrechen",
		"base.ui.menu.settings.save_failed": "Einstellungen konnten nicht gespeichert werden.",
		"base.ui.menu.footer": "Hoch/Runter oder Steuerkreuz: Fokus · Enter/A: öffnen · Esc/B: zurück",
		# Bildschirmleser-Namen und begrenzte Beschreibungen (docs/86 §5).
		"base.ui.menu.a11y.menu": "Hauptmenü",
		"base.ui.menu.a11y.hint": "Hilfe zum ausgewählten Eintrag",
		"base.ui.menu.a11y.footer": "Steuerung",
		"base.ui.menu.a11y.settings_body": "Einstellungsdetails",
		"base.ui.menu.a11y.volume_hint": "Gesamtlautstärke, 0 bis 100 Prozent",
		"base.ui.menu.a11y.volume_value": "Wert der Gesamtlautstärke",
		"base.ui.menu.a11y.mute_hint": "Schaltet sämtliches Spielaudio stumm",
		"base.ui.menu.a11y.rebind_hint": "Belegt nacheinander die vier Bewegungstasten neu; Escape bricht ab.",
		"base.ui.menu.a11y.capture": "Tastenbelegung",
		"base.ui.menu.a11y.capture_idle": "Keine Aufnahme aktiv.",
		"base.ui.menu.a11y.window_hint": "Fenster, Vollbild oder rahmenlos; wird mit Speichern gesichert.",
		"base.ui.menu.a11y.save_hint": "Speichert Lautstärke und Stummschaltung und schließt die Einstellungen",
		"base.ui.menu.a11y.cancel_hint": "Verwirft Änderungen und schließt die Einstellungen",
		"base.ui.menu.a11y.status": "Einstellungsstatus",
		"base.ui.menu.a11y.status_idle": "Kein Fehler",
		# Overlay bei Inhaltskonflikt (docs/05 §Content-mismatch client screen).
		"base.ui.content_mismatch.title": "Inhalt stimmt nicht überein",
		"base.ui.content_mismatch.code": "Servercode: {value}",
		"base.ui.content_mismatch.message": "Servernachricht: {value}",
		"base.ui.content_mismatch.client_hash": "Client-Content-Hash: {value}",
		"base.ui.content_mismatch.none": "(keine)",
		"base.ui.content_mismatch.instruction": "Installiere das exakte Inhalts-Paket des Servers (das Paket, dessen Content-Hash zur Server-Vorgabe passt), und verbinde dich dann erneut.",
		"base.ui.content_mismatch.safety": "Dieser Bildschirm lädt, ersetzt oder speichert keine Inhalte. Der Server hat hello abgelehnt, daher wurde kein Sitzungs- oder Weltzustand geladen.",
		"base.ui.content_mismatch.retry": "Erneut versuchen",
		"base.ui.content_mismatch.quit": "Beenden",
	},
}

const LanguagePacks = preload("res://language_packs.gd")

## Built-in display names, deliberately outside `TABLES` so the gated
## editor/world key counts do not move when a pack is loaded.
const LANGUAGE_NAMES := {"en": "English", "de": "Deutsch"}

static var _packs: Array = []
static var _skipped_packs: Array = []
static var _pack_codes: PackedStringArray = PackedStringArray()
static var _pack_dir: String = ""
## Lifecycle: the first `WorldI18n.new()` of a process scans the pack directory
## once, so packs installed in `user://languages/` before launch are active on
## the first frame. Scene changes construct new tables but reuse this state, and
## `reload_language_packs()` replaces the arrays wholesale, so neither path can
## double-read the directory, duplicate a pack code, or repeat a skip warning.
static var _discovery_done := false
## Effective root of the last scan (`_pack_dir` already resolved through the
## `LanguagePacks` override). Empty until the first scan.
static var _loaded_dir := ""

var _locale: String = DEFAULT_LOCALE
## Test-only pseudo-locale table (layout long-text pass). Keys map to the
## generator output from `scripts/check_pseudo_locale.py`; empty in play.
var _override_table: Dictionary = {}


func _init(locale: String = "") -> void:
	ensure_language_packs_loaded()
	_locale = _resolve_locale(locale)


## Switch the active locale. Codes such as `de_DE` map to their language and
## unsupported locales fall back to English. Returns the resolved locale.
func set_locale(locale: String) -> String:
	var value := locale.strip_edges().to_lower().replace("-", "_")
	if _pack_codes.has(value):
		_locale = value
		return _locale
	_locale = _resolve_locale(locale)
	return _locale


## Load `user://languages` (or the override set by
## `LanguagePacks.set_dir_override`) once per process. First frame and any
## explicit caller share the same guard, so repeated construction or a scene
## change never pays for a second startup scan. Safe to call at any time after
## the engine has a user data directory; the first call is the discovery.
static func ensure_language_packs_loaded() -> void:
	if _discovery_done:
		return
	reload_language_packs()


## Point discovery at `dir` (test override) and reload immediately. An
## unchanged effective directory is a no-op, which keeps startup discovery and
## a redundant `set_language_pack_dir("")` from scanning twice. Pass `force` to
## rescan the same directory after adding or removing files.
static func set_language_pack_dir(dir: String, force: bool = false) -> void:
	_pack_dir = dir.strip_edges()
	if not force and _discovery_done and _effective_pack_dir() == _loaded_dir:
		return
	reload_language_packs()


## Rescan the pack directory. Deterministic: packs are sorted by code and a
## malformed file is skipped with a reason code, never an error. The result is
## assigned wholesale (never appended), so repeated reloads cannot duplicate
## entries, and a removed file disappears on the next scan.
static func reload_language_packs() -> void:
	var root := _effective_pack_dir()
	var result: Dictionary = LanguagePacks.load_all(_pack_dir)
	_packs = result.get("packs", [])
	_skipped_packs = result.get("skipped", [])
	_pack_codes = PackedStringArray()
	for pack in _packs:
		_pack_codes.append(str((pack as Dictionary).get("code", "")))
	_loaded_dir = root
	_discovery_done = true


## `_pack_dir` when set, otherwise the loader's default/override directory.
static func _effective_pack_dir() -> String:
	var trimmed := _pack_dir.strip_edges()
	return trimmed if not trimmed.is_empty() else LanguagePacks.pack_dir()


## EN, DE, then loaded packs in code order.
static func available_locales() -> PackedStringArray:
	var codes := PackedStringArray(["en", "de"])
	for code in _pack_codes:
		if code != "en" and code != "de":
			codes.append(code)
	return codes


static func pack_count() -> int:
	return _packs.size()


static func skipped_packs() -> Array:
	return _skipped_packs.duplicate(true)


static func language_name(code: String) -> String:
	if LANGUAGE_NAMES.has(code):
		return str(LANGUAGE_NAMES[code])
	for pack in _packs:
		var entry: Dictionary = pack
		if str(entry.get("code", "")) == code:
			return str(entry.get("name", code))
	return str(code)


## Keys a pack supplies that English does not (diagnostics only).
func missing_key_count(locale: String = "") -> int:
	var code := locale if not locale.is_empty() else _locale
	var pack := _pack_for(code)
	if pack.is_empty():
		return 0
	var keys: Dictionary = pack.get("keys", {})
	var english: Dictionary = TABLES.get("en", {})
	var missing := 0
	for key in keys.keys():
		if not english.has(key):
			missing += 1
	return missing


static func _pack_for(code: String) -> Dictionary:
	for pack in _packs:
		var entry: Dictionary = pack
		if str(entry.get("code", "")) == code:
			return entry
	return {}


static func _pack_table(code: String) -> Dictionary:
	var pack := _pack_for(code)
	if pack.is_empty():
		return {}
	return pack.get("keys", {})


func locale() -> String:
	return _locale


## Direction of the active locale, driven by the loaded packs and the
## `LanguagePacks` closed table (`ar`, `he`, `fa`, `ur` + regions -> rtl).
func direction() -> String:
	return direction_for(_locale)


## Direction of `locale`, using the currently discovered packs. Unknown codes
## resolve to `ltr`; a pack `direction` field wins when present.
static func direction_for(locale: String) -> String:
	return LanguagePacks.direction(locale, _packs)


## Replace every lookup with a smoke-generated table until cleared. This is a
## deterministic long-text harness hook, not a player-facing locale.
func set_override_table(table: Dictionary) -> void:
	_override_table = table


func has_override_table() -> bool:
	return not _override_table.is_empty()


## Resolve a key in the active locale, then English, then `!key!`.
func t(key: String, params = {}) -> String:
	var value := ""
	if not _override_table.is_empty():
		value = str(_override_table.get(key, ""))
	if value == "":
		value = raw(key, _locale)
	if value == "":
		value = raw(key, DEFAULT_LOCALE)
	if value == "":
		return "!%s!" % key
	return _apply_params(value, params)


## Locale-aware whole number for HUD/dashboard values.
## `1234` -> `1,234` (EN) / `1.234` (DE). Floats round to the nearest whole
## number; NaN/INF render as `—`; anything unreadable renders as `0`.
func format_int(value = 0) -> String:
	if value is int:
		return _group_digits(str(value))
	if value is float:
		if not is_finite(value):
			return NOT_AVAILABLE
		return _format_decimal(value, 0)
	if value is String and value.is_valid_float():
		return format_int(float(value))
	return "0"


## Locale-aware fixed-point number. `format_float(1234.5, 1)` ->
## `1,234.5` (EN) / `1.234,5` (DE). `decimals` is clamped to 0..6; NaN/INF
## render as `—`; anything unreadable renders as zero with the same decimals.
func format_float(value = 0.0, decimals: int = 0) -> String:
	var places := clampi(decimals, 0, MAX_DECIMALS)
	if value is int:
		return _format_decimal(float(value), places)
	if value is float:
		if not is_finite(value):
			return NOT_AVAILABLE
		return _format_decimal(value, places)
	if value is String and value.is_valid_float():
		return format_float(float(value), places)
	return _format_decimal(0.0, places)


func raw(key: String, locale: String = "") -> String:
	var code := locale if not locale.is_empty() else _locale
	var table: Dictionary = TABLES.get(code, {})
	if table.is_empty() and _pack_codes.has(code):
		table = _pack_table(code)
	return str(table.get(key, ""))


func has_key(key: String, locale: String = "") -> bool:
	var code := locale if not locale.is_empty() else _locale
	var table: Dictionary = TABLES.get(code, {})
	if table.is_empty() and _pack_codes.has(code):
		table = _pack_table(code)
	return table.has(key)


## Localized advisor title for a stable code such as `city.budget_deficit`.
## Unknown codes, and codes without a DE key, keep the bridge title in English
## until the Rust protocol carries code+params.
func advisor_title(code: String, fallback: String) -> String:
	var key := "base.advisor.%s.title" % code
	if has_key(key) or has_key(key, DEFAULT_LOCALE):
		return t(key)
	return fallback


func advisor_detail(code: String, fallback: String, params = {}) -> String:
	var key := "base.advisor.%s.detail" % code
	if has_key(key) or has_key(key, DEFAULT_LOCALE):
		return t(key, params)
	return fallback


func keys(locale: String = "") -> PackedStringArray:
	var code := locale if not locale.is_empty() else _locale
	var table: Dictionary = TABLES.get(code, {})
	if table.is_empty() and _pack_codes.has(code):
		table = _pack_table(code)
	var result := PackedStringArray()
	for key in table.keys():
		result.append(str(key))
	result.sort()
	return result


## Keys present in `reference` but missing from `target`.
func missing_keys(reference: String, target: String) -> PackedStringArray:
	var reference_table: Dictionary = TABLES.get(reference, {})
	var target_table: Dictionary = TABLES.get(target, {})
	var missing := PackedStringArray()
	for key in reference_table.keys():
		if not target_table.has(key):
			missing.append(str(key))
	missing.sort()
	return missing


static func _resolve_locale(code: String) -> String:
	var value := code.strip_edges().to_lower().replace("-", "_")
	if value.is_empty():
		value = OS.get_locale().strip_edges().to_lower().replace("-", "_")
	var language := value.get_slice("_", 0)
	if SUPPORTED_LOCALES.has(language):
		return language
	if _pack_codes.has(language):
		return language
	return DEFAULT_LOCALE


func _format_decimal(value: float, decimals: int) -> String:
	var text := (("%." + str(decimals) + "f") % value)
	# `%.0f` prints `-0` for small negative values; show zero without a sign.
	if text.begins_with("-") and _is_zero_text(text.substr(1)):
		text = text.substr(1)
	var parts := text.split(".")
	var whole := _group_digits(parts[0])
	if decimals <= 0:
		return whole
	var fraction: String = parts[1] if parts.size() > 1 else ""
	if fraction.length() < decimals:
		fraction += "0".repeat(decimals - fraction.length())
	return whole + _decimal_separator() + fraction


func _group_digits(text: String) -> String:
	if text.begins_with("-"):
		return "-" + _group_digits(text.substr(1))
	if text.begins_with("+"):
		return _group_digits(text.substr(1))
	var digits := text if not text.is_empty() else "0"
	var grouped := digits
	if digits.length() > 3:
		var parts := PackedStringArray()
		var first := digits.length() % 3
		if first > 0:
			parts.append(digits.substr(0, first))
		for index in range(first, digits.length(), 3):
			parts.append(digits.substr(index, 3))
		grouped = _group_separator().join(parts)
	return grouped


func _is_zero_text(text: String) -> bool:
	for index in text.length():
		var character := text.substr(index, 1)
		if character != "0" and character != ".":
			return false
	return true


func _decimal_separator() -> String:
	return "," if _locale == "de" else "."


func _group_separator() -> String:
	return "." if _locale == "de" else ","


func _apply_params(text: String, params) -> String:
	var result := text
	if params is Dictionary:
		for key in params.keys():
			result = result.replace("{%s}" % str(key), str(params[key]))
	elif params is Array:
		for index in params.size():
			result = result.replace("{%d}" % index, str(params[index]))
	elif params != null:
		result = result.replace("{0}", str(params))
	return result
