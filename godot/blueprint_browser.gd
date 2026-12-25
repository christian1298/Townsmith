extends Control

const UiFocus = preload("res://ui_focus.gd")

## Standalone read-only browser for a content-addressed blueprint library.
##
## This page is deliberately outside the world scene and the in-game dashboard:
## it owns one `TownsmithCore` instance and only calls the data-only bridge
## enumeration (`blueprint_library_entries`, plus
## `blueprint_library_entries_with_active` and
## `blueprint_library_resolve_dependencies` for the session-only dependency
## activation). Packages live under `<root>/<first-two-hex>/<hash>.tsbp` and are
## stored by BLAKE3 content hash; see `docs/98 - Blueprint Editor Guide.md`.
## The browser never inserts, deletes, or mutates a library or a world;
## activating declared dependencies only fills an in-memory set for this
## process.
##
## Run:
##   godot --path godot res://blueprint_browser.tscn
##   godot --path godot res://blueprint_browser.tscn -- --root /abs/library
##   godot --path godot res://blueprint_browser.tscn -- --thumbnails /abs/thumbnails
##   godot --headless --path godot res://blueprint_browser.tscn -- --library-browser-smoke
##   godot --headless --path godot res://blueprint_browser.tscn -- --dependency-smoke
##
## Thumbnails follow the editor rule from `docs/98 - Blueprint Editor Guide.md`
## §18: `<thumbnails>/<hash-without-blake3>.png`. The thumbnail root defaults to
## the sibling `thumbnails/` directory of the library root, so `--root` controls
## both the list and the gallery (the default root and the default thumbnail
## root are both under `user://blueprints/`). `--thumbnails <absolute path>`
## points at a non-sibling store, for example the canonical
## `user://blueprints/thumbnails` when `--root` is an external library.
##
## Headless smoke: saves two small deterministic `.tsbp` packages through the
## editor bridge, inserts both into a temp library, writes one fixture PNG, and
## needs sorted rows with non-empty names/hashes, the summary count/checksum,
## selection-driven details, one preview and one explicit no-preview state, the
## empty-root state, the missing-root error, a relative-root rejection, and two
## refreshes that leave the library checksum unchanged. Final marker:
##   BLUEPRINT_BROWSER status=ok checks=<N> rows=3 thumbs=1 missing=1
##   filter=1 keys=1 sort=1 copy=1 deps=1 gallery=1 depsort=1
##   BLUEPRINT_ACTIVATION_PREVIEW status=ok blockers=<N> adds=<N>
##   ready=1 blocked=1 order=1
##
## Dependency smoke: builds a chain, a missing id, a cycle, and a duplicate id,
## then drives Activate dependencies through keyboard and pad. Final marker:
##   BLUEPRINT_DEPS status=ok checks=<N> resolved=1 order=1 missing=1 cycle=1
##   idempotent=1 duplicate=1 cancel=1 pad=1 a11y=1 i18n=1 readonly=1
##
## EN and DE strings live in the local `STRINGS` table, matching the standalone
## scene pattern; the smoke asserts key parity, non-empty values, and a German
## render. Display numbers go through `WorldI18n.format_int`/`format_float` so
## the tool follows the EN/DE number rules from `docs/16 - Localization.md`.
## Package ids, names, hashes, and bridge error codes are data and stay verbatim.

const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const UiMotion = preload("res://ui_motion.gd")
## Shared design system (docs/13 §7).
const Design = preload("res://ui_theme.gd")
const MenuSettings = preload("res://menu_settings.gd")
const MpPlacementUi = preload("res://mp_placement_ui.gd")

const DEFAULT_ROOT := "user://blueprints/library"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "blueprint_browser.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const SMOKE_DIR_NAME := "blueprint_browser_smoke"
const SHORT_HASH_CHARS := 12
const THUMBNAIL_DIR_NAME := "thumbnails"
const THUMBNAIL_SIZE := 128
const ROW_THUMBNAIL_SIZE := 24
## Gallery cards: three per row, a square preview, and a muted placeholder tile
## for packages without a readable thumbnail (never an error state).
const GALLERY_COLUMNS := 3
const GALLERY_CARD_WIDTH := 176
const GALLERY_CARD_HEIGHT := 196
const GALLERY_THUMBNAIL_SIZE := 96
const GALLERY_PLACEHOLDER_COLOR := Design.SURFACE_ALT
const VIEW_LIST := "list"
const VIEW_GALLERY := "gallery"
## Explicit missing value for a field or dependency the selected entry does not
## report; the copy-details summary never invents a zero for an absent field.
const NOT_AVAILABLE := "—"

## Screen-reader names and descriptions are bounded so a long package name or
## bridge code cannot flood an assistive-technology announcement. Status text
## shares the description budget so a live announcement stays polite and short.
const MAX_A11Y_NAME := 120
const MAX_A11Y_DESCRIPTION := 160
const MAX_STATUS_LENGTH := 160
## Confirmation fade. `UiMotion.duration` collapses it to zero under Reduced
## motion, so the panel appears in the calling frame with no Tween.
const ACTIVATION_FADE_SECONDS := 0.12

## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants). The summary and state lines are polite; the footer is
## assertive only while it shows an error.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2

const OK_COLOR := Design.SUCCESS
const ERROR_COLOR := Design.DANGER
const MUTED_COLOR := Design.TEXT_MUTED
const TEXT_COLOR := Design.TEXT
const FOCUS_COLOR := Design.FOCUS

## Keyboard ownership rule: while the filter owns focus it keeps Up/Down/Home/
## End for text navigation; only Tab/Shift+Tab, Enter, and Esc leave the field.
## Everywhere else the list owns the arrow keys. This is deterministic and
## documented in `docs/98 - Blueprint Editor Guide.md` §17.
const FOCUS_FILTER := "filter"
const FOCUS_LIST := "list"
const SORT_MODES := ["hash", "name", "recent", "size", "deps"]

const STRINGS := {
	"en": {
		"title": "Blueprint library",
		"subtitle": (
			"Read-only browser for a content-addressed .tsbp library. "
			+ "The bridge validates the root; nothing here inserts, deletes, or saves."
		),
		"root_label": "Root",
		"root_hint": "Absolute directory, or user:// path",
		"refresh": "Refresh",
		"filter_label": "Filter",
		"filter_hint": "Name, id, or hash",
		"back": "Back (Esc)",
		"entries_heading": "Entries",
		"entries_hint": "Sort and filter the library. Select a row to inspect it.",
		"sort_label": "Sort",
		"sort_hash": "Hash",
		"sort_name": "Name",
		"sort_recent": "Recent",
		"sort_size": "Size",
		"sort_deps": "Dependencies",
		"mode_list": "List",
		"mode_gallery": "Gallery",
		"gallery_aria": "Thumbnail cards of the visible blueprints. Select a card to inspect the package.",
		"gallery_missing": "No preview",
		"details_heading": "Details",
		"copy_hash": "Copy hash",
		"copy_details": "Copy details",
		"export_tsv": "Export TSV",
		"export_summary": "Blueprint library — {count} blueprints · {bytes} B · checksum {checksum}",
		"export_scope": "Full catalog export: {rows} rows · independent of filter, sort, gallery, and selection",
		"export_col_hash": "Hash",
		"export_col_short_hash": "Short hash",
		"export_col_name": "Name",
		"export_col_id": "Id",
		"export_col_bytes": "Bytes",
		"export_col_footprint": "Footprint",
		"export_col_bounds": "Bounds",
		"export_col_dependencies": "Dependencies",
		"export_col_ready": "Activation ready",
		"export_col_blockers": "Activation blockers",
		"export_col_adds": "Definitions added",
		"export_col_preview": "Preview",
		"export_col_modified": "Modified",
		"export_col_missing": "Missing",
		"export_none": "none",
		"export_ready": "Ready",
		"export_blocked": "Blocked",
		"export_dep_present": "{id} · present",
		"export_dep_missing": "{id} · missing",
		"export_blocker_line": "{id} · {code}",
		"export_add_line": "{kind}: {id}",
		"export_reason_hash": "hash unavailable",
		"export_reason_short_hash": "short hash unavailable",
		"export_reason_name": "name unavailable",
		"export_reason_id": "id unavailable",
		"export_reason_bytes": "bytes unavailable",
		"export_reason_footprint": "footprint unavailable",
		"export_reason_bounds": "bounds unavailable",
		"export_reason_dependencies": "dependencies unavailable",
		"export_reason_dependency_entry": "dependency entry invalid",
		"export_reason_ready": "readiness unavailable",
		"export_reason_blockers": "blockers unavailable",
		"export_reason_blocker_entry": "blocker entry invalid",
		"export_reason_adds": "definitions unavailable",
		"export_reason_add_entry": "definition entry invalid",
		"export_reason_preview": "preview unavailable",
		"export_reason_modified": "modified time unavailable",
		"keys_hint": (
			"↑/↓ select · Home/End · Tab filter/list · Y or Ctrl+C copy hash · "
			+ "Ctrl+Shift+C copy details · G gallery · Enter read-only · Esc back"
		),
		"current_row": "Row {index} of {count}: {name}",
		"current_none": "No visible rows.",
		"summary": "{count} blueprints · {bytes} B · checksum {checksum}",
		"summary_filtered": "{visible} of {count} blueprints · {bytes} B · checksum {checksum}",
		"summary_skipped": "{skipped} skipped",
		"summary_error": "Library unavailable: {code}",
		"empty": "No blueprints in this library yet.",
		"empty_filter": "No packages match \"{text}\".",
		"error": "Cannot read this library root: {code}",
		"details_none": "No entry selected.",
		"details_name": "Name: {name}",
		"details_id": "Id: {id}",
		"details_hash": "Hash: {hash}",
		"details_bytes": "Size: {bytes} B",
		"details_footprint": "Footprint: {x} × {z} m",
		"details_bounds": "Bounds: {x} × {y} × {z} m",
		"details_bytes_missing": "Size: —",
		"details_footprint_missing": "Footprint: —",
		"details_bounds_missing": "Bounds: —",
		"details_preview": "Preview: {state}",
		"details_deps": "Dependencies:",
		"details_deps_none": "Dependencies: none",
		"details_dep_present": "  {id} · present",
		"details_dep_missing": "  {id} · missing",
		"preview_heading": "Preview activation",
		"preview_ready": "Ready to activate.",
		"preview_blocked": "Activation blocked ({count}):",
		"preview_adds": "Would add {count} definition(s):",
		"preview_adds_none": "Would add no definitions.",
		"preview_add_line": "  {kind}: {id}",
		"preview_block_deps_missing": "  {id} · missing dependency (deps.missing)",
		"preview_block_id_duplicate": "  {id} · already active with different content (id.duplicate)",
		"preview_block_kind_conflict": "  {id} · claimed by another library package (kind.conflict)",
		"preview_block_content_mismatch": "  {id} · world content differs (content.mismatch)",
		"preview_block_package_corrupt": "  Package bytes are unreadable (package.corrupt)",
		"preview_block_other": "  {code} · {id}",
		"activate_deps": "Activate dependencies",
		"activate_confirm_heading": "Activate {count} resolved package(s)?",
		"activate_confirm_line": "  {index}. {id} · {hash}",
		"activate_confirm_satisfied": "Already satisfied: {ids}",
		"activate_confirm_note": "Session only: the library and world are not changed.",
		"activate_confirm_ok": "Activate",
		"activate_confirm_cancel": "Cancel",
		"message_activate_none": "No dependencies to activate.",
		"message_activate_blocked": "Cannot activate dependencies: {code}.",
		"message_activate_satisfied": "Dependencies already satisfied.",
		"message_activate_done": "Activated {count} dependency package(s).",
		"message_activate_cancelled": "Activation cancelled.",
		"message_activate_unavailable": "Dependency activation is unavailable.",
		"message_activate_invalid": "Dependency plan is invalid: {reason}.",
		"row_deps_suffix": " [deps]",
		"preview_none": "No preview available.",
		"preview_loaded": "Thumbnail loaded.",
		"row": "{name}  ·  {hash}  ·  {bytes} B  ·  {footprint} m",
		"message_loaded": "Loaded {count} blueprints.",
		"message_filtered": "Showing {visible} of {count} blueprints.",
		"message_empty": "The library is empty.",
		"message_error": "Could not read the library: {code}",
		"message_readonly": "Read-only browser: Enter does not load a package.",
		"message_copied": "Hash copied.",
		"message_copy_none": "Select a package first.",
		"message_copy_details_copied": "Details copied.",
		"message_copy_details_no_clipboard": "Clipboard unavailable; details recorded.",
		"message_copy_details_empty": "No package details to copy.",
		"message_exported": "Exported {rows} blueprints to {file}.",
		"message_export_empty": "No blueprints to export.",
		"message_export_unavailable": "Library unavailable; nothing to export.",
		"message_export_too_large": "Library too large to export.",
		"message_export_failed": "Export failed: {reason}.",
		"a11y_title_name": "Blueprint library",
		"a11y_title_desc": "Read-only list of packages stored in a local blueprint library.",
		"a11y_subtitle_name": "About this browser",
		"a11y_subtitle_desc": "Explains the local blueprint library and its read-only scope.",
		"a11y_root_name": "Library root",
		"a11y_root_desc": "Absolute directory or user:// path containing content-addressed .tsbp packages.",
		"a11y_refresh_name": "Refresh",
		"a11y_refresh_desc": "Re-reads the library. Read-only; nothing is inserted, deleted, or saved.",
		"a11y_filter_name": "Filter blueprints",
		"a11y_filter_desc": "Case-insensitive substring filter over package name, id, short hash, and full hash.",
		"a11y_list_name": "Blueprint entries",
		"a11y_list_desc": "Sorted by content hash. Select a package to inspect it.",
		"a11y_preview_name": "Blueprint preview",
		"a11y_preview_desc": "Thumbnail of the selected package, or a no-preview state when the image is missing or unreadable.",
		"a11y_preview_state_name": "Preview state",
		"a11y_preview_state_desc": "Whether the selected package has a readable thumbnail image.",
		"a11y_back_name": "Back",
		"a11y_back_desc": "Closes the browser. Same as pressing Escape.",
		"a11y_summary_name": "Library summary",
		"a11y_summary_desc": "Package count, total bytes, and library checksum.",
		"a11y_details_name": "Selected blueprint",
		"a11y_details_desc": "Id, hash, size, footprint, bounds, dependencies, and read-only activation preview of the selected package.",
		"a11y_state_name": "Library state",
		"a11y_state_desc": "Empty, loaded, or error state for the current root.",
		"a11y_message_name": "Browser status",
		"a11y_message_desc": "Result of the last action or refresh.",
		"a11y_current_name": "Current blueprint row",
		"a11y_current_desc": "Position and name of the selected visible row.",
		"a11y_keys_name": "Keyboard shortcuts",
		"a11y_keys_desc": "Arrow keys select rows, Home and End jump, Tab switches the filter and list, Y or Control+C copies the selected hash, Control+Shift+C copies package details, Escape goes back.",
		"a11y_copy_name": "Copy hash",
		"a11y_copy_desc": "Copies the selected package's full content hash to the clipboard. Read-only; the library is never written.",
		"a11y_copy_details_name": "Copy details",
		"a11y_copy_details_desc": "Copies a plain-text summary of the selected package and its activation preview. Read-only.",
		"a11y_export_name": "Export TSV",
		"a11y_export_desc": "Writes the full blueprint catalog as TSV under user://exports. Read-only; the library is never changed.",
		"a11y_activate_name": "Activate dependencies",
		"a11y_activate_desc": "Resolves the selected package's library dependencies and activates them for this session after confirmation.",
		"a11y_activate_confirm_name": "Activation confirmation",
		"a11y_activate_confirm_desc": "Names the packages to activate in order. Confirm activates them; Cancel changes nothing.",
		"a11y_activate_ok_name": "Activate",
		"a11y_activate_ok_desc": "Activates the resolved dependency packages for this session.",
		"a11y_activate_cancel_name": "Cancel",
		"a11y_activate_cancel_desc": "Closes the confirmation without activating or writing anything.",
	},
	"de": {
		"title": "Bauplanbibliothek",
		"subtitle": (
			"Schreibgeschützter Browser für eine inhaltsadressierte .tsbp-Bibliothek. "
			+ "Die Bridge prüft die Wurzel; hier wird nichts eingefügt, gelöscht oder gespeichert."
		),
		"root_label": "Wurzel",
		"root_hint": "Absolutes Verzeichnis oder user://-Pfad",
		"refresh": "Aktualisieren",
		"filter_label": "Filter",
		"filter_hint": "Name, Kennung oder Hash",
		"back": "Zurück (Esc)",
		"entries_heading": "Einträge",
		"entries_hint": "Bibliothek sortieren und filtern. Eintrag auswählen, um ihn anzusehen.",
		"sort_label": "Sortierung",
		"sort_hash": "Hash",
		"sort_name": "Name",
		"sort_recent": "Neueste",
		"sort_size": "Größe",
		"sort_deps": "Abhängigkeiten",
		"mode_list": "Liste",
		"mode_gallery": "Galerie",
		"gallery_aria": "Miniaturkarten der sichtbaren Baupläne. Karte auswählen, um das Paket anzusehen.",
		"gallery_missing": "Keine Vorschau",
		"details_heading": "Details",
		"copy_hash": "Hash kopieren",
		"copy_details": "Details kopieren",
		"export_tsv": "TSV exportieren",
		"export_summary": "Bauplanbibliothek — {count} Baupläne · {bytes} B · Prüfsumme {checksum}",
		"export_scope": "Vollständiger Katalogexport: {rows} Zeilen · unabhängig von Filter, Sortierung, Galerie und Auswahl",
		"export_col_hash": "Hash",
		"export_col_short_hash": "Kurz-Hash",
		"export_col_name": "Name",
		"export_col_id": "Kennung",
		"export_col_bytes": "Bytes",
		"export_col_footprint": "Grundfläche",
		"export_col_bounds": "Ausdehnung",
		"export_col_dependencies": "Abhängigkeiten",
		"export_col_ready": "Aktivierung bereit",
		"export_col_blockers": "Aktivierungsblocker",
		"export_col_adds": "Hinzugefügte Definitionen",
		"export_col_preview": "Vorschau",
		"export_col_modified": "Geändert",
		"export_col_missing": "Fehlend",
		"export_none": "keine",
		"export_ready": "Bereit",
		"export_blocked": "Blockiert",
		"export_dep_present": "{id} · vorhanden",
		"export_dep_missing": "{id} · fehlt",
		"export_blocker_line": "{id} · {code}",
		"export_add_line": "{kind}: {id}",
		"export_reason_hash": "Hash nicht verfügbar",
		"export_reason_short_hash": "Kurz-Hash nicht verfügbar",
		"export_reason_name": "Name nicht verfügbar",
		"export_reason_id": "Kennung nicht verfügbar",
		"export_reason_bytes": "Bytes nicht verfügbar",
		"export_reason_footprint": "Grundfläche nicht verfügbar",
		"export_reason_bounds": "Ausdehnung nicht verfügbar",
		"export_reason_dependencies": "Abhängigkeiten nicht verfügbar",
		"export_reason_dependency_entry": "Abhängigkeitseintrag ungültig",
		"export_reason_ready": "Bereitschaft nicht verfügbar",
		"export_reason_blockers": "Blocker nicht verfügbar",
		"export_reason_blocker_entry": "Blockereintrag ungültig",
		"export_reason_adds": "Definitionen nicht verfügbar",
		"export_reason_add_entry": "Definitionseintrag ungültig",
		"export_reason_preview": "Vorschau nicht verfügbar",
		"export_reason_modified": "Änderungszeit nicht verfügbar",
		"keys_hint": (
			"↑/↓ Auswahl · Pos1/Ende · Tab Filter/Liste · Y oder Strg+C Hash kopieren · "
			+ "Strg+Umschalt+C Details kopieren · G Galerie · Enter liest nicht · Esc zurück"
		),
		"current_row": "Zeile {index} von {count}: {name}",
		"current_none": "Keine sichtbaren Zeilen.",
		"summary": "{count} Baupläne · {bytes} B · Prüfsumme {checksum}",
		"summary_filtered": "{visible} von {count} Bauplänen · {bytes} B · Prüfsumme {checksum}",
		"summary_skipped": "{skipped} übersprungen",
		"summary_error": "Bibliothek nicht verfügbar: {code}",
		"empty": "Noch keine Baupläne in dieser Bibliothek.",
		"empty_filter": "Keine Pakete passen zu \"{text}\".",
		"error": "Bibliothekswurzel nicht lesbar: {code}",
		"details_none": "Kein Eintrag ausgewählt.",
		"details_name": "Name: {name}",
		"details_id": "Kennung: {id}",
		"details_hash": "Hash: {hash}",
		"details_bytes": "Größe: {bytes} B",
		"details_footprint": "Grundfläche: {x} × {z} m",
		"details_bounds": "Ausdehnung: {x} × {y} × {z} m",
		"details_bytes_missing": "Größe: —",
		"details_footprint_missing": "Grundfläche: —",
		"details_bounds_missing": "Ausdehnung: —",
		"details_preview": "Vorschau: {state}",
		"details_deps": "Abhängigkeiten:",
		"details_deps_none": "Abhängigkeiten: keine",
		"details_dep_present": "  {id} · vorhanden",
		"details_dep_missing": "  {id} · fehlt",
		"preview_heading": "Aktivierungsvorschau",
		"preview_ready": "Bereit zur Aktivierung.",
		"preview_blocked": "Aktivierung blockiert ({count}):",
		"preview_adds": "Würde {count} Definition(en) hinzufügen:",
		"preview_adds_none": "Würde keine Definitionen hinzufügen.",
		"preview_add_line": "  {kind}: {id}",
		"preview_block_deps_missing": "  {id} · fehlende Abhängigkeit (deps.missing)",
		"preview_block_id_duplicate": "  {id} · bereits aktiv mit anderem Inhalt (id.duplicate)",
		"preview_block_kind_conflict": "  {id} · von einem anderen Bibliothekspaket beansprucht (kind.conflict)",
		"preview_block_content_mismatch": "  {id} · Weltinhalt weicht ab (content.mismatch)",
		"preview_block_package_corrupt": "  Paketdaten nicht lesbar (package.corrupt)",
		"preview_block_other": "  {code} · {id}",
		"activate_deps": "Abhängigkeiten aktivieren",
		"activate_confirm_heading": "{count} aufgelöste Paket(e) aktivieren?",
		"activate_confirm_line": "  {index}. {id} · {hash}",
		"activate_confirm_satisfied": "Bereits erfüllt: {ids}",
		"activate_confirm_note": "Nur für diese Sitzung: Bibliothek und Welt werden nicht geändert.",
		"activate_confirm_ok": "Aktivieren",
		"activate_confirm_cancel": "Abbrechen",
		"message_activate_none": "Keine Abhängigkeiten zu aktivieren.",
		"message_activate_blocked": "Abhängigkeiten nicht aktivierbar: {code}.",
		"message_activate_satisfied": "Abhängigkeiten sind bereits erfüllt.",
		"message_activate_done": "{count} Abhängigkeitspaket(e) aktiviert.",
		"message_activate_cancelled": "Aktivierung abgebrochen.",
		"message_activate_unavailable": "Abhängigkeitsaktivierung ist nicht verfügbar.",
		"message_activate_invalid": "Abhängigkeitsplan ist ungültig: {reason}.",
		"row_deps_suffix": " [Abhäng.]",
		"preview_none": "Keine Vorschau verfügbar.",
		"preview_loaded": "Miniatur geladen.",
		"row": "{name}  ·  {hash}  ·  {bytes} B  ·  {footprint} m",
		"message_loaded": "{count} Baupläne geladen.",
		"message_filtered": "{visible} von {count} Bauplänen werden angezeigt.",
		"message_empty": "Die Bibliothek ist leer.",
		"message_error": "Bibliothek nicht lesbar: {code}",
		"message_readonly": "Schreibgeschützter Browser: Enter lädt kein Paket.",
		"message_copied": "Hash kopiert.",
		"message_copy_none": "Zuerst ein Paket auswählen.",
		"message_copy_details_copied": "Details kopiert.",
		"message_copy_details_no_clipboard": "Zwischenablage nicht verfügbar; Details erfasst.",
		"message_copy_details_empty": "Keine Paketdetails zum Kopieren.",
		"message_exported": "{rows} Baupläne nach {file} exportiert.",
		"message_export_empty": "Keine Baupläne zum Exportieren.",
		"message_export_unavailable": "Bibliothek nicht verfügbar; nichts zum Exportieren.",
		"message_export_too_large": "Bibliothek zu groß für den Export.",
		"message_export_failed": "Export fehlgeschlagen: {reason}.",
		"a11y_title_name": "Bauplanbibliothek",
		"a11y_title_desc": "Schreibgeschützte Liste der Pakete in einer lokalen Bauplanbibliothek.",
		"a11y_subtitle_name": "Über diesen Browser",
		"a11y_subtitle_desc": "Erklärt die lokale Bauplanbibliothek und ihren schreibgeschützten Umfang.",
		"a11y_root_name": "Bibliothekswurzel",
		"a11y_root_desc": "Absolutes Verzeichnis oder user://-Pfad mit inhaltsadressierten .tsbp-Paketen.",
		"a11y_refresh_name": "Aktualisieren",
		"a11y_refresh_desc": "Liest die Bibliothek neu. Schreibgeschützt; nichts wird eingefügt, gelöscht oder gespeichert.",
		"a11y_filter_name": "Baupläne filtern",
		"a11y_filter_desc": "Groß-/Kleinschreibung-unabhängiger Teilstringfilter über Paketname, Kennung, Kurz-Hash und vollen Hash.",
		"a11y_list_name": "Bauplan-Einträge",
		"a11y_list_desc": "Nach Inhalts-Hash sortiert. Paket auswählen, um es anzusehen.",
		"a11y_preview_name": "Bauplan-Vorschau",
		"a11y_preview_desc": "Miniatur des ausgewählten Pakets oder ein Kein-Vorschau-Zustand, wenn das Bild fehlt oder unlesbar ist.",
		"a11y_preview_state_name": "Vorschauzustand",
		"a11y_preview_state_desc": "Ob das ausgewählte Paket eine lesbare Miniatur hat.",
		"a11y_back_name": "Zurück",
		"a11y_back_desc": "Schließt den Browser. Entspricht der Escape-Taste.",
		"a11y_summary_name": "Bibliotheksübersicht",
		"a11y_summary_desc": "Paketanzahl, Gesamtbytes und Bibliotheks-Prüfsumme.",
		"a11y_details_name": "Ausgewählter Bauplan",
		"a11y_details_desc": "Kennung, Hash, Größe, Grundfläche, Ausdehnung, Abhängigkeiten und schreibgeschützte Aktivierungsvorschau des ausgewählten Pakets.",
		"a11y_state_name": "Bibliothekszustand",
		"a11y_state_desc": "Leer-, Lade- oder Fehlerzustand für die aktuelle Wurzel.",
		"a11y_message_name": "Browser-Status",
		"a11y_message_desc": "Ergebnis der letzten Aktion oder Aktualisierung.",
		"a11y_current_name": "Aktuelle Bauplan-Zeile",
		"a11y_current_desc": "Position und Name der ausgewählten sichtbaren Zeile.",
		"a11y_keys_name": "Tastenkürzel",
		"a11y_keys_desc": "Pfeiltasten wählen Zeilen, Pos1 und Ende springen, Tab wechselt Filter und Liste, Y oder Strg+C kopiert den ausgewählten Hash, Strg+Umschalt+C kopiert Paketdetails, Escape geht zurück.",
		"a11y_copy_name": "Hash kopieren",
		"a11y_copy_desc": "Kopiert den vollständigen Inhalts-Hash des ausgewählten Pakets in die Zwischenablage. Schreibgeschützt; die Bibliothek wird nie geschrieben.",
		"a11y_copy_details_name": "Details kopieren",
		"a11y_copy_details_desc": "Kopiert eine Klartext-Zusammenfassung des ausgewählten Pakets und seiner Aktivierungsvorschau. Schreibgeschützt.",
		"a11y_export_name": "TSV exportieren",
		"a11y_export_desc": "Schreibt den vollständigen Bauplankatalog als TSV unter user://exports. Schreibgeschützt; die Bibliothek wird nie geändert.",
		"a11y_activate_name": "Abhängigkeiten aktivieren",
		"a11y_activate_desc": "Löst Abhängigkeiten des gewählten Pakets auf und aktiviert sie nach Bestätigung für diese Sitzung.",
		"a11y_activate_confirm_name": "Aktivierungsbestätigung",
		"a11y_activate_confirm_desc": "Nennt die zu aktivierenden Pakete in Reihenfolge. Bestätigen aktiviert; Abbrechen ändert nichts.",
		"a11y_activate_ok_name": "Aktivieren",
		"a11y_activate_ok_desc": "Aktiviert die aufgelösten Abhängigkeitspakete für diese Sitzung.",
		"a11y_activate_cancel_name": "Abbrechen",
		"a11y_activate_cancel_desc": "Schließt die Bestätigung ohne Aktivierung oder Schreibzugriff.",
	},
}

var smoke_mode := false
## Focused dependency-activation contract: same scene, own fixture library and
## marker, so the browser smoke's row counts stay unchanged.
var dependency_smoke_mode := false
## External smoke harness flag: build the UI but leave refresh, deferred focus,
## and interactive input to the harness.
var test_mode := false

var _i18n
var _core = null
var _locale := "en"
var _locale_override := ""
var _root_text := DEFAULT_ROOT
var _root_resolved := ""
var _filter_text := ""
var _filter_updating := false
var _thumbnails_text := ""
var _thumbnail_root := ""
var _thumbnail_cache: Dictionary = {}
var _thumbnail_decodes := 0

var _ok := false
var _error := ""
var _count := 0
var _entry_count := 0
var _total_bytes := 0
var _skipped := 0
var _checksum := ""
var _entries: Array = []
var _selected_hash := ""
var _message_is_error := false
## Refusals can stay polite even when they use the error colour.
var _message_polite := false
## Last hash pushed (or, headless, recorded) by the copy action. Kept even when a
## later copy fails, so "select a package" never erases a real value.
var _last_copied_hash := ""
var _copy_requests := 0
var _last_copy_result: Dictionary = {}
## Last plain-text details summary pushed (or, headless, recorded) by the
## copy-details action. Kept even when a later copy fails.
var _last_copied_details := ""
var _copy_details_requests := 0
var _last_copy_details_result: Dictionary = {}
## Last file export action state. The export is the full modeled catalog,
## never the filtered/sorted/gallery view or the selection.
var _export_requests := 0
var _last_exported_text := ""
var _last_export_path := ""
var _last_export_result: Dictionary = {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES

var _title_label: Label
var _subtitle_label: Label
var _root_label: Label
var _root_edit: LineEdit
var _refresh_button: Button
var _filter_label: Label
var _filter_edit: LineEdit
var _filter_row: HBoxContainer
var _sort_label: Label
var _sort_button: OptionButton
var _view_button: Button
var _gallery_scroll: ScrollContainer
var _gallery: GridContainer
## Cards keyed by package hash for the current gallery rebuild. Empty in list
## mode; the cards themselves are freed on every rebuild.
var _gallery_cards: Dictionary = {}
var _back_button: Button
var _current_label: Label
var _keys_hint_label: Label
var _focus_ring: Panel
var _summary_label: Label
var _entries_heading: Label
var _entries_hint: Label
var _list_panel: PanelContainer
var _list: ItemList
var _list_state_label: Label
var _details_heading: Label
var _details_label: Label
var _copy_button: Button
var _copy_details_button: Button
var _export_button: Button
var _activation_button: Button
var _activation_confirm: PanelContainer
var _activation_confirm_label: Label
var _activation_ok_button: Button
var _activation_cancel_button: Button
var _preview_rect: TextureRect
var _preview_state_label: Label
var _message_label: Label

var _focus_region := FOCUS_LIST
var _leave_requests := 0
var _sort_mode := "hash"
## Session-only view mode. List stays the default; nothing persists to disk.
var _view_mode := VIEW_LIST
var _mtime_by_hash: Dictionary = {}
## Session activation set for declared dependencies. It lives only in this
## process: the browser never writes the library or a world. Ids are unique so
## a repeated activation reports them as satisfied instead of duplicating.
var _active_mods: Array = []
var _active_packs: Array = []
## Library root the session activation set belongs to. Changing the root
## clears the set so ids from one library never leak into another.
var _active_library_root := ""
## Plan waiting for confirmation. Empty when no confirmation is open.
var _activation_pending: Dictionary = {}
var _activation_requests := 0
var _activation_commits := 0
var _activation_cancels := 0
var _last_activation_result: Dictionary = {}
## `true` when the last confirmation appeared without a tween (Reduced motion).
var _activation_instant := true
var _activation_tween: Tween


func _ready() -> void:
	_parse_args()
	_i18n = WorldI18n.new()
	_locale = _i18n.locale()
	if not _locale_override.is_empty():
		_locale = _normalized_locale(_locale_override)
		_i18n.set_locale(_locale)
	if smoke_mode or dependency_smoke_mode:
		_locale = "en"
		_i18n.set_locale("en")
	_core = TownsmithCore.new()
	_build_ui()
	_apply_direction()
	_apply_static_text()
	_root_edit.text = _root_text
	if test_mode:
		return
	call_deferred("_apply_initial_focus")
	if dependency_smoke_mode:
		_run_dependency_smoke()
	elif smoke_mode:
		_run_smoke()
	else:
		_refresh()


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--library-browser-smoke" or arg == "--smoke":
			smoke_mode = true
		elif arg == "--dependency-smoke":
			dependency_smoke_mode = true
		elif arg == "--root" and index + 1 < args.size():
			index += 1
			_root_text = args[index]
		elif arg == "--thumbnails" and index + 1 < args.size():
			index += 1
			_thumbnails_text = args[index]
		elif arg == "--locale" and index + 1 < args.size():
			index += 1
			_locale_override = args[index]
		index += 1


# --- Bridge ----------------------------------------------------------------

## Read the current root through the data-only bridge. The catalog validator
## normalizes every entry and returns a stable error code; a malformed record
## fails the read instead of being partially trusted.
func _refresh() -> void:
	var resolved := _resolve_root(_root_edit.text)
	_root_resolved = str(resolved.get("root", ""))
	if _root_resolved != _active_library_root:
		_active_library_root = _root_resolved
		_active_mods.clear()
		_active_packs.clear()
		_activation_pending = {}
		_close_activation_confirm()
	_thumbnail_root = _resolve_thumbnail_root(_thumbnails_text, _root_resolved)
	_thumbnail_cache.clear()
	_thumbnail_decodes = 0
	if not bool(resolved.get("ok", false)):
		_apply_error(str(resolved.get("error", "root_invalid")))
		_set_message(_t("message_error", {"code": _error}), true)
		return
	var catalog: Dictionary = MpPlacementUi.load_catalog(
		_core, _root_resolved, true, _active_mods, _active_packs
	)
	if not bool(catalog.get("ok", false)):
		_apply_error(str(catalog.get("error", "catalog_failed")))
		_set_message(_t("message_error", {"code": _error}), true)
		return

	_ok = true
	_error = ""
	_count = int(catalog.get("count", 0))
	_total_bytes = int(catalog.get("total_bytes", 0))
	_entry_count = int(catalog.get("entry_count", 0))
	_skipped = int(catalog.get("skipped", 0))
	_checksum = str(catalog.get("checksum", ""))
	_entries = []
	var raw_entries = catalog.get("entries", [])
	if raw_entries is Array:
		for entry in raw_entries:
			if entry is Dictionary:
				_entries.append(entry)
	_entries.sort_custom(_entry_before)
	_mtime_by_hash.clear()
	for entry in _entries:
		var hash := str(entry.get("hash", ""))
		var base := hash.trim_prefix(MpPlacementUi.BLUEPRINT_HASH_PREFIX)
		var path := _root_resolved.path_join(base.substr(0, 2)).path_join(base + ".tsbp")
		_mtime_by_hash[hash] = FileAccess.get_modified_time(path)

	_rebuild_list()
	_rebuild_gallery()
	_update_summary()
	_update_list_state()
	_update_message()
	_refresh_accessibility()


func _apply_error(code: String) -> void:
	_ok = false
	_error = code
	_count = 0
	_entry_count = 0
	_total_bytes = 0
	_skipped = 0
	_checksum = ""
	_entries = []
	_selected_hash = ""
	_thumbnail_cache.clear()
	_thumbnail_decodes = 0
	if _list != null:
		_list.clear()
	_clear_gallery()
	_update_current_row()
	_update_details()
	_update_summary()
	_update_list_state()
	_refresh_accessibility()


## Bridge roots must be absolute and free of `..`; `user://` is globalized
## first. A relative root is a local error before any bridge call.
func _resolve_root(text: String) -> Dictionary:
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		return {"ok": false, "root": "", "error": "root_empty"}
	if trimmed.begins_with("user://") or trimmed.begins_with("res://"):
		return {
			"ok": true,
			"root": ProjectSettings.globalize_path(trimmed),
			"error": "",
		}
	if trimmed.is_absolute_path():
		return {"ok": true, "root": trimmed, "error": ""}
	return {"ok": false, "root": trimmed, "error": "root_not_absolute"}


## Thumbnail root rule: a sibling `thumbnails/` directory of the library root,
## which matches `user://blueprints/library` -> `user://blueprints/thumbnails`.
## An explicit `--thumbnails` path wins so an external library can still read
## the canonical store. A relative override silently disables previews: this
## scene is read-only and never turns a bad preview root into an error.
func _resolve_thumbnail_root(text: String, library_root: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		if library_root.strip_edges().is_empty():
			return ""
		return library_root.get_base_dir().path_join(THUMBNAIL_DIR_NAME)
	if trimmed.begins_with("user://") or trimmed.begins_with("res://"):
		return ProjectSettings.globalize_path(trimmed)
	if trimmed.is_absolute_path():
		return trimmed
	return ""


## Resolve one package's preview file, or an empty path when it cannot exist.
func _thumbnail_path(hash: String) -> String:
	if _thumbnail_root.is_empty():
		return ""
	var base := hash.trim_prefix(MpPlacementUi.BLUEPRINT_HASH_PREFIX)
	if base.is_empty():
		return ""
	return _thumbnail_root.path_join(base + ".png")


## Load a package thumbnail at most once per refresh. A missing or corrupt PNG
## caches an explicit no-preview result; it never raises or opens a dialog.
func _thumbnail_for(hash: String) -> Dictionary:
	if hash.is_empty():
		return {"ok": false, "texture": null}
	if _thumbnail_cache.has(hash):
		return _thumbnail_cache[hash]
	_thumbnail_decodes += 1
	var result := {"ok": false, "texture": null}
	var path := _thumbnail_path(hash)
	if not path.is_empty() and FileAccess.file_exists(path):
		var image := Image.new()
		var error := image.load(path)
		if error == OK and not image.is_empty():
			result = {"ok": true, "texture": ImageTexture.create_from_image(image)}
	_thumbnail_cache[hash] = result
	return result


# --- Browser state ---------------------------------------------------------

## Deterministic read-only snapshot for tests: bridge success, library count,
## the visible (filtered) rows, the selected hash, the active filter, and the
## last error code.
func browser_snapshot() -> Dictionary:
	var rows: Array = []
	var visible := _visible_entries()
	for entry in visible:
		var footprint: Array = entry.get("footprint_m", [0.0, 0.0])
		rows.append({
			"hash": str(entry.get("hash", "")),
			"short_hash": _short_hash(str(entry.get("hash", ""))),
			"name": str(entry.get("name", "")),
			"bytes": int(entry.get("bytes", 0)),
			"footprint_m": [float(footprint[0]), float(footprint[1])],
			"text": _row_text(entry),
		})
	return {
		"ok": _ok,
		"count": _count,
		"visible": rows.size(),
		"filter": _filter_text,
		"rows": rows,
		"selected": _selected_hash,
		"error": _error,
		"focus": _focus_region,
		"leaves": _leave_requests,
		"current": _current_label.text if _current_label != null else "",
		"last_copied": _last_copied_hash,
		"copy_requests": _copy_requests,
		"last_copied_details": _last_copied_details,
		"copy_details_requests": _copy_details_requests,
	}


## Case-insensitive substring match over name, id, short hash, and full hash.
## An empty (or whitespace-only) filter matches every package.
func _filter_matches(entry: Dictionary) -> bool:
	var needle := _filter_text.strip_edges().to_lower()
	if needle.is_empty():
		return true
	var hash := str(entry.get("hash", ""))
	var fields: Array = [
		str(entry.get("name", "")),
		str(entry.get("id", "")),
		_short_hash(hash),
		hash,
	]
	for field in fields:
		if str(field).to_lower().contains(needle):
			return true
	return false


func _visible_entries() -> Array:
	var visible: Array = []
	for entry in _entries:
		if _filter_text.strip_edges().is_empty() or _filter_matches(entry):
			visible.append(entry)
	visible.sort_custom(_sort_before)
	return visible


func _entry_before(left: Dictionary, right: Dictionary) -> bool:
	return str(left.get("hash", "")) < str(right.get("hash", ""))


## View sort with deterministic ties. Default `hash` keeps the previous order.
func _sort_before(left: Dictionary, right: Dictionary) -> bool:
	var left_hash := str(left.get("hash", ""))
	var right_hash := str(right.get("hash", ""))
	var left_name := str(left.get("name", "")).to_lower()
	var right_name := str(right.get("name", "")).to_lower()
	match _sort_mode:
		"name":
			if left_name != right_name:
				return left_name < right_name
		"recent":
			var left_time := int(_mtime_by_hash.get(left_hash, 0))
			var right_time := int(_mtime_by_hash.get(right_hash, 0))
			if left_time != right_time:
				return left_time > right_time
		"size":
			var left_bytes := int(left.get("bytes", 0))
			var right_bytes := int(right.get("bytes", 0))
			if left_bytes != right_bytes:
				return left_bytes > right_bytes
		"deps":
			# Resolved packages group first; only `resolved` decides the group,
			# so a package whose declared dependencies did resolve is not
			# special. Within a group the hash tiebreak below applies.
			var left_resolved := bool(left.get("resolved", true))
			var right_resolved := bool(right.get("resolved", true))
			if left_resolved != right_resolved:
				return left_resolved
	return left_hash < right_hash


func _find_entry(hash: String) -> Dictionary:
	if hash.is_empty():
		return {}
	for entry in _entries:
		if str(entry.get("hash", "")) == hash:
			return entry
	return {}


func _row_text(entry: Dictionary) -> String:
	var footprint: Array = entry.get("footprint_m", [0.0, 0.0])
	var text := _t("row", {
		"name": str(entry.get("name", "")),
		"hash": _short_hash(str(entry.get("hash", ""))),
		"bytes": _i18n.format_int(int(entry.get("bytes", 0))),
		"footprint": "%s × %s" % [
			_i18n.format_float(float(footprint[0]), 1),
			_i18n.format_float(float(footprint[1]), 1),
		],
	})
	if not bool(entry.get("resolved", true)):
		text += _t("row_deps_suffix")
	return text


func _short_hash(hash: String) -> String:
	var hex := hash
	var prefix := MpPlacementUi.BLUEPRINT_HASH_PREFIX
	if hex.begins_with(prefix):
		hex = hex.substr(prefix.length())
	return prefix + hex.left(SHORT_HASH_CHARS)


func _rebuild_list() -> void:
	if _list == null:
		return
	_list.clear()
	_list.fixed_icon_size = Vector2i(ROW_THUMBNAIL_SIZE, ROW_THUMBNAIL_SIZE)
	_list.icon_mode = ItemList.ICON_MODE_LEFT
	var visible := _visible_entries()
	for entry in visible:
		var hash := str(entry.get("hash", ""))
		_list.add_item(_row_text(entry))
		var index := _list.item_count - 1
		_list.set_item_metadata(index, hash)
		var thumb := _thumbnail_for(hash)
		if bool(thumb.get("ok", false)):
			_list.set_item_icon(index, thumb["texture"])
	# A filter that hides the current selection falls back to the first visible
	# row, never to a hidden package. Zero visible rows clear the selection.
	var selected_visible := false
	for index in range(_list.item_count):
		if str(_list.get_item_metadata(index)) == _selected_hash:
			selected_visible = true
			break
	if not selected_visible:
		_selected_hash = (
			str(visible[0].get("hash", "")) if not visible.is_empty() else ""
		)
	if _selected_hash.is_empty():
		_list.deselect_all()
	else:
		for index in range(_list.item_count):
			if str(_list.get_item_metadata(index)) == _selected_hash:
				_list.select(index)
				break
	_update_current_row()
	_update_details()


## Rebuild the gallery from the visible entries. Gated on the view mode so list
## mode pays nothing; the thumbnail cache is shared with the list, so a mode
## toggle never re-decodes a preview. One pass, no per-frame work.
func _rebuild_gallery() -> void:
	_clear_gallery()
	if _gallery == null or _view_mode != VIEW_GALLERY:
		return
	_gallery.columns = GALLERY_COLUMNS
	for entry in _visible_entries():
		var hash := str(entry.get("hash", ""))
		var card := _build_gallery_card(entry)
		_gallery.add_child(card)
		_gallery_cards[hash] = card
	_sync_gallery_selection()


func _clear_gallery() -> void:
	_gallery_cards.clear()
	if _gallery == null:
		return
	for child in _gallery.get_children():
		_gallery.remove_child(child)
		child.queue_free()


## One focusable card per visible package: thumbnail (or the muted no-preview
## tile), name, short hash, and a `[deps]` marker for packages the library
## cannot activate. Text and previews come from the per-refresh cache.
func _build_gallery_card(entry: Dictionary) -> Button:
	var hash := str(entry.get("hash", ""))
	var entry_name := str(entry.get("name", ""))
	var card := Button.new()
	card.name = "Card"
	card.toggle_mode = true
	card.focus_mode = Control.FOCUS_ALL
	card.custom_minimum_size = Vector2(GALLERY_CARD_WIDTH, GALLERY_CARD_HEIGHT)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("normal", Design.row_style(Design.ROW_NORMAL))
	card.add_theme_stylebox_override("hover", Design.row_style(Design.ROW_HOVER))
	card.add_theme_stylebox_override("pressed", Design.row_style(Design.ROW_SELECTED))
	card.add_theme_stylebox_override("focus", Design.row_style(Design.ROW_FOCUS))
	card.set_meta("hash", hash)
	card.pressed.connect(_on_card_pressed.bind(hash))
	var description := _t("gallery_aria")
	var preview := _thumbnail_for(hash)
	var has_preview := bool(preview.get("ok", false))
	if not has_preview:
		description = "%s · %s" % [description, _t("gallery_missing")]
	card.accessibility_name = _bounded_name("%s · %s" % [entry_name, _short_hash(hash)])
	card.accessibility_description = _bounded(description)
	card.tooltip_text = card.accessibility_name
	var box := VBoxContainer.new()
	box.name = "Body"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 8.0
	box.offset_top = 8.0
	box.offset_right = -8.0
	box.offset_bottom = -8.0
	box.add_theme_constant_override("separation", 4)
	card.add_child(box)
	if has_preview:
		var thumb := TextureRect.new()
		thumb.name = "Thumbnail"
		thumb.texture = preview["texture"]
		thumb.custom_minimum_size = Vector2(0.0, GALLERY_THUMBNAIL_SIZE)
		thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		thumb.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(thumb)
	else:
		var placeholder := ColorRect.new()
		placeholder.name = "NoPreview"
		placeholder.color = GALLERY_PLACEHOLDER_COLOR
		placeholder.custom_minimum_size = Vector2(0.0, GALLERY_THUMBNAIL_SIZE)
		placeholder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		placeholder.tooltip_text = _t("gallery_missing")
		box.add_child(placeholder)
	var name_label := Label.new()
	name_label.name = "Name"
	name_label.text = entry_name
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	name_label.add_theme_color_override("font_color", TEXT_COLOR)
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(name_label)
	var hash_label := Label.new()
	hash_label.name = "ShortHash"
	hash_label.text = _short_hash(hash)
	hash_label.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	hash_label.add_theme_color_override("font_color", MUTED_COLOR)
	hash_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(hash_label)
	if not bool(entry.get("resolved", true)):
		var deps_label := Label.new()
		deps_label.name = "Deps"
		deps_label.text = _t("row_deps_suffix").strip_edges()
		deps_label.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
		deps_label.add_theme_color_override("font_color", ERROR_COLOR)
		deps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(deps_label)
	return card


func _on_card_pressed(hash: String) -> void:
	_select_hash(hash)


## Mirror the list selection onto the cards. `set_pressed_no_signal` keeps a
## rebuild or an arrow-key move from looping back into selection.
func _sync_gallery_selection() -> void:
	for raw in _gallery_cards:
		var card: Button = _gallery_cards[raw]
		if not is_instance_valid(card):
			continue
		card.set_pressed_no_signal(str(raw) == _selected_hash)


func _toggle_view_mode() -> void:
	_set_view_mode(VIEW_GALLERY if _view_mode == VIEW_LIST else VIEW_LIST)


## Session-only view switch. List mode restores the unchanged list path; the
## gallery rebuilds from the same visible entries, so the selection survives a
## toggle whenever its hash is still visible. Nothing is persisted.
## Toolbar toggle: the button label names the mode it switches to.
func _on_view_toggled(pressed: bool) -> void:
	_set_view_mode(VIEW_GALLERY if pressed else VIEW_LIST)


func _set_view_mode(mode: String) -> void:
	_view_mode = VIEW_GALLERY if mode == VIEW_GALLERY else VIEW_LIST
	var gallery_on := _view_mode == VIEW_GALLERY
	if _list != null:
		_list.visible = not gallery_on
	if _gallery_scroll != null:
		_gallery_scroll.visible = gallery_on
	if _view_button != null:
		_view_button.set_pressed_no_signal(gallery_on)
		_view_button.text = _t("mode_list" if gallery_on else "mode_gallery")
	if gallery_on:
		_rebuild_gallery()
	else:
		_clear_gallery()
	_sync_gallery_selection()
	_refresh_accessibility()


## Index of the selected hash among the visible rows, or -1 when the filter
## hides it. This is the single source of truth for wrap-around navigation.
func _selected_visible_index() -> int:
	if _list == null or _selected_hash.is_empty():
		return -1
	for index in range(_list.item_count):
		if str(_list.get_item_metadata(index)) == _selected_hash:
			return index
	return -1


## Visible marker and screen-reader announcement for the current row. The
## position is formatted through WorldI18n so EN/DE number rules hold.
func _update_current_row() -> void:
	if _current_label == null:
		return
	var visible := _visible_entries()
	var index := _selected_visible_index()
	if index < 0 or visible.is_empty():
		_current_label.text = _t("current_none")
		return
	var entry: Dictionary = visible[index]
	_current_label.text = _t("current_row", {
		"index": _i18n.format_int(index + 1),
		"count": _i18n.format_int(visible.size()),
		"name": str(entry.get("name", "")),
	})


func _select_hash(hash: String) -> void:
	_selected_hash = hash if not _find_entry(hash).is_empty() else ""
	for index in range(_list.item_count):
		if str(_list.get_item_metadata(index)) == _selected_hash:
			_list.select(index)
			break
	_update_current_row()
	_update_details()
	_sync_gallery_selection()
	_refresh_accessibility()


## Copy the selected package's full `blake3:<hex>` to the OS clipboard.
##
## The browser stays read-only: this writes the clipboard and the status line,
## never the library, a package, or a thumbnail. A headless display server (or
## one without a clipboard feature) is a no-op-but-record path: the value is
## still stored in `_last_copied_hash` so tests and assistive technology can
## assert it, and the success only claims the copy was recorded, not that a
## clipboard existed. With no selection the call reports a bounded "select a
## package" status and leaves the previous value untouched.
func copy_selected_hash() -> Dictionary:
	_copy_requests += 1
	var result := {"ok": false, "hash": "", "clipboard": false, "written": false}
	var entry := _find_entry(_selected_hash)
	if entry.is_empty():
		_last_copy_result = result
		_set_message(_t("message_copy_none"), false)
		return result
	var hash := str(entry.get("hash", ""))
	if hash.is_empty():
		_last_copy_result = result
		_set_message(_t("message_copy_none"), false)
		return result
	_last_copied_hash = hash
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(hash)
		result["written"] = true
	result["clipboard"] = has_clipboard and not headless
	result["ok"] = true
	result["hash"] = hash
	_last_copy_result = result
	_set_message(_t("message_copied"), false)
	return result


func _update_details() -> void:
	if _details_label == null:
		return
	var entry := _find_entry(_selected_hash)
	var details_available := false
	if _copy_button != null:
		_copy_button.disabled = entry.is_empty()
	if entry.is_empty():
		_details_label.text = _t("details_none")
		_apply_preview("")
	else:
		_apply_preview(_selected_hash)
		_details_label.text = _details_panel_text(entry)
		details_available = not _details_summary_for_entry(entry).strip_edges().is_empty()
	if _copy_details_button != null:
		_copy_details_button.visible = details_available
		_copy_details_button.disabled = not details_available
		_copy_details_button.focus_mode = (
			Control.FOCUS_ALL if details_available else Control.FOCUS_NONE
		)
		if not details_available and _copy_details_button.has_focus():
			_copy_details_button.release_focus()
	_update_activation_button()
	_update_export_button()


## The details pane body (without the separate preview-state label above it):
## deterministic order name, id, hash, size, footprint, bounds, dependencies,
## then the read-only activation preview.
func _details_panel_text(entry: Dictionary) -> String:
	var parts := PackedStringArray([
		_t("details_name", {"name": _field_or_dash(entry, "name")}),
		_t("details_id", {"id": _field_or_dash(entry, "id")}),
		_t("details_hash", {"hash": _field_or_dash(entry, "hash")}),
		_details_bytes_line(entry),
		_details_footprint_line(entry),
		_details_bounds_line(entry),
		_dependencies_text(entry),
		"",
		_activation_preview_text(entry),
	])
	return "\n".join(parts)


## Details section for the read-only activation preview. Blockers come from the
## catalog's per-entry preview in stable code/id order; adds are the definitions
## activation would contribute. Activation itself is never offered here.
func _activation_preview_text(entry: Dictionary) -> String:
	var blockers: Array = entry.get("preview_blockers", [])
	var adds: Array = entry.get("preview_adds", [])
	var lines := PackedStringArray([_t("preview_heading")])
	if blockers.is_empty():
		lines.append(_t("preview_ready"))
	else:
		lines.append(_t("preview_blocked", {
			"count": _i18n.format_int(blockers.size()),
		}))
		for raw in blockers:
			if typeof(raw) != TYPE_DICTIONARY:
				continue
			lines.append(_preview_blocker_text(raw))
	if adds.is_empty():
		lines.append(_t("preview_adds_none"))
	else:
		lines.append(_t("preview_adds", {
			"count": _i18n.format_int(adds.size()),
		}))
		for raw in adds:
			if typeof(raw) != TYPE_DICTIONARY:
				continue
			var add: Dictionary = raw
			var add_id := str(add.get("id", ""))
			if add_id.is_empty():
				continue
			lines.append(_t("preview_add_line", {
				"kind": str(add.get("kind", "")),
				"id": add_id,
			}))
	return "\n".join(lines)


## Localized human line for one blocker. Unknown codes fall back to the code and
## id so a newer bridge code is still visible instead of being dropped.
func _preview_blocker_text(blocker: Dictionary) -> String:
	var code := str(blocker.get("code", ""))
	var blocker_id := str(blocker.get("id", ""))
	var key := "preview_block_" + code.replace(".", "_")
	if code.is_empty() or not STRINGS["en"].has(key):
		return _t("preview_block_other", {"code": code, "id": blocker_id})
	if code == "package.corrupt":
		return _t(key)
	return _t(key, {"id": blocker_id})


## Details lines for declared dependencies: each id is shown with a present or
## missing marker from the catalog's read-only local inspect. Packs are
## prefixed so a mod and a pack sharing a namespace stay distinguishable.
func _dependencies_text(entry: Dictionary) -> String:
	var declared: Array = entry.get("dependencies", [])
	if declared.is_empty():
		return _t("details_deps_none")
	var lines := PackedStringArray([_t("details_deps")])
	for raw in declared:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var dependency: Dictionary = raw
		var dependency_id := str(dependency.get("id", ""))
		if dependency_id.is_empty():
			continue
		if str(dependency.get("kind", "mod")) == "resource_pack":
			dependency_id = "pack:" + dependency_id
		var marker := _t(
			"details_dep_present" if bool(dependency.get("present", false)) else "details_dep_missing",
			{"id": dependency_id}
		)
		lines.append(marker)
	return "\n".join(lines)


## Plain-text details summary copied by the **Copy details** action. It is the
## same modeled detail as the details pane in the same deterministic order,
## plus the explicit thumbnail preview state and no library paths or invented
## fields. Absent fields render as an explicit `—`.
func details_summary_text() -> String:
	var entry := _find_entry(_selected_hash)
	if entry.is_empty():
		return ""
	return _details_summary_for_entry(entry)


func _details_summary_for_entry(entry: Dictionary) -> String:
	var hash := _field_or_dash(entry, "hash")
	var preview := _thumbnail_for(str(entry.get("hash", "")))
	var preview_state := _t(
		"preview_loaded" if bool(preview.get("ok", false)) else "preview_none"
	)
	var parts := PackedStringArray([
		_t("details_name", {"name": _field_or_dash(entry, "name")}),
		_t("details_id", {"id": _field_or_dash(entry, "id")}),
		_t("details_hash", {"hash": hash}),
		_details_bytes_line(entry),
		_details_footprint_line(entry),
		_details_bounds_line(entry),
		_t("details_preview", {"state": preview_state}),
		_dependencies_text(entry),
		"",
		_activation_preview_text(entry),
	])
	return "\n".join(parts)


func _field_or_dash(entry: Dictionary, key: String) -> String:
	if not entry.has(key):
		return NOT_AVAILABLE
	var raw = entry.get(key)
	if raw == null:
		return NOT_AVAILABLE
	var text := str(raw).strip_edges()
	return text if not text.is_empty() else NOT_AVAILABLE


func _finite_number(value) -> bool:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		return false
	return is_finite(float(value))


func _details_bytes_line(entry: Dictionary) -> String:
	if not entry.has("bytes"):
		return _t("details_bytes_missing")
	var raw = entry.get("bytes")
	if not _finite_number(raw) or float(raw) < 0.0:
		return _t("details_bytes_missing")
	return _t("details_bytes", {"bytes": _i18n.format_int(int(raw))})


func _details_footprint_line(entry: Dictionary) -> String:
	var footprint = entry.get("footprint_m", null)
	if not (footprint is Array) or (footprint as Array).size() < 2:
		return _t("details_footprint_missing")
	var values: Array = footprint
	if not _finite_number(values[0]) or not _finite_number(values[1]):
		return _t("details_footprint_missing")
	if float(values[0]) < 0.0 or float(values[1]) < 0.0:
		return _t("details_footprint_missing")
	return _t("details_footprint", {
		"x": _i18n.format_float(float(values[0]), 1),
		"z": _i18n.format_float(float(values[1]), 1),
	})


func _details_bounds_line(entry: Dictionary) -> String:
	var bounds = entry.get("bounds_m", null)
	if not (bounds is Array) or (bounds as Array).size() < 3:
		return _t("details_bounds_missing")
	var values: Array = bounds
	for index in range(3):
		if not _finite_number(values[index]) or float(values[index]) < 0.0:
			return _t("details_bounds_missing")
	return _t("details_bounds", {
		"x": _i18n.format_float(float(values[0]), 1),
		"y": _i18n.format_float(float(values[1]), 1),
		"z": _i18n.format_float(float(values[2]), 1),
	})


## Write text to the OS clipboard, or report the explicit unavailable reason
## (headless display server or no clipboard feature). Callers still record the
## text so headless tests and assistive technology can assert the exact value.
func _write_clipboard(text: String) -> Dictionary:
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


func _copy_details_message(status: String) -> String:
	match status:
		"copied":
			return _t("message_copy_details_copied")
		"unavailable":
			return _t("message_copy_details_no_clipboard")
		"empty":
			return _t("message_copy_details_empty")
		_:
			return _t("message_copy_none")


## Copy the selected package's deterministic localized plain-text details
## summary to the clipboard. Read-only over the library/world: only the
## clipboard, status line, and last-result record change. An empty library or
## absent selection refuses without erasing an earlier recorded summary; a
## headless or clipboard-less display records the exact text and reports the
## clipboard-unavailable status instead of pretending it wrote.
func copy_selected_details() -> Dictionary:
	_copy_details_requests += 1
	var result := {
		"ok": false,
		"status": "none",
		"hash": _selected_hash,
		"text": "",
		"clipboard": false,
		"written": false,
		"reason": "none",
	}
	var entry := _find_entry(_selected_hash)
	if entry.is_empty():
		if _entries.is_empty():
			result["status"] = "empty"
			result["reason"] = "empty"
		_last_copy_details_result = result
		_set_message(_copy_details_message(str(result["status"])), false)
		return result
	var summary := _details_summary_for_entry(entry)
	if summary.strip_edges().is_empty():
		result["status"] = "empty"
		result["reason"] = "empty"
		_last_copy_details_result = result
		_set_message(_copy_details_message("empty"), false)
		return result
	var hash := str(entry.get("hash", ""))
	var clip := _write_clipboard(summary)
	result["ok"] = true
	result["hash"] = hash
	result["text"] = summary
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["reason"] = str(clip.get("reason", ""))
	result["status"] = "copied" if bool(result["written"]) else "unavailable"
	_last_copied_details = summary
	_last_copy_details_result = result
	_set_message(_copy_details_message(str(result["status"])), false)
	return result


## Full modeled package catalog as deterministic TSV, independent of the
## active filter, sort, gallery/list mode, selection, and visible row count.
## Order is stable ascending full hash (then id and name as deterministic
## ties), never the visible payload order. Every absent, invalid, wrong-type,
## or non-finite field renders `—` with a localized reason in the trailing
## Missing column; no value or row is fabricated.

func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func export_requests() -> int:
	return _export_requests


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic catalog; non-positive values restore the shipped constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func _export_has_model() -> bool:
	return _ok and not _entries.is_empty()


func _on_export_pressed() -> void:
	export_library()


func _update_export_button() -> void:
	if _export_button == null:
		return
	var available := _export_has_model()
	_export_button.visible = available
	_export_button.disabled = not available
	_export_button.focus_mode = Control.FOCUS_ALL if available else Control.FOCUS_NONE
	if not available and _export_button.has_focus():
		_export_button.release_focus()
	_update_action_neighbors()


# --- Dependency activation --------------------------------------------------
#
# The browser resolves a selected package's declared dependencies against the
# library through `blueprint_library_resolve_dependencies` and, after an
# explicit confirmation, records the resolved package ids in a session-only
# activation set. The library and any world stay untouched; the set is used for
# the catalog's present markers and read-only preview until the process exits.
# Activation is idempotent: an id already in the set is reported satisfied and
# never appended twice.

## Declared dependencies of the selected entry, normalized by the catalog.
func _selected_dependencies() -> Array:
	var entry := _find_entry(_selected_hash)
	if entry.is_empty():
		return []
	var declared: Variant = entry.get("dependencies", [])
	return declared if declared is Array else []


## Session activation set as sorted copies, used by the bridge and the smoke.
func active_content() -> Dictionary:
	return {"mods": _active_mods.duplicate(), "packs": _active_packs.duplicate()}


func activation_requests() -> int:
	return _activation_requests


func activation_commits() -> int:
	return _activation_commits


func activation_cancels() -> int:
	return _activation_cancels


func activation_confirmation_open() -> bool:
	return _activation_confirm != null and _activation_confirm.visible


func activation_confirmation_text() -> String:
	if _activation_confirm_label == null:
		return ""
	return _activation_confirm_label.text


func activation_pending() -> Dictionary:
	return _activation_pending.duplicate(true)


func last_activation_result() -> Dictionary:
	return _last_activation_result.duplicate(true)


## `true` when the last confirmation appeared without a tween.
func activation_instant() -> bool:
	return _activation_instant


## The running game version for `dependencies.game` checks. The project does not
## define one, so an empty string skips the check; a build that sets
## `application/config/version` gets it automatically.
func _game_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "")).strip_edges()


## Show the action only while the selection declares dependencies.
func _update_activation_button() -> void:
	if _activation_button == null:
		return
	var available := not _selected_dependencies().is_empty()
	_activation_button.visible = available
	_activation_button.disabled = not available
	_activation_button.focus_mode = (
		Control.FOCUS_ALL if available else Control.FOCUS_NONE
	)
	if not available:
		_close_activation_confirm()
		if _activation_button.has_focus():
			_activation_button.release_focus()
	_update_action_neighbors()


func _on_activate_pressed() -> void:
	request_dependency_activation()


func _on_activate_ok_pressed() -> void:
	confirm_dependency_activation()


func _on_activate_cancel_pressed() -> void:
	cancel_dependency_activation()


## Resolve the selected package's declared dependency closure.
##
## The bridge call is read-only. A refused plan (missing, cycle, duplicate,
## ambiguous, version) never opens a confirmation and leaves the session set
## untouched. An already-satisfied plan reports success without a dialog, which
## is the idempotent path.
func request_dependency_activation() -> Dictionary:
	_activation_requests += 1
	var result := {
		"ok": false,
		"status": "none",
		"requested": "",
		"order": [],
		"satisfied": [],
		"blockers": [],
	}
	var entry := _find_entry(_selected_hash)
	if entry.is_empty() or _selected_dependencies().is_empty():
		_last_activation_result = result
		_set_message(_t("message_activate_none"), false)
		return result
	if _core == null or not _core.has_method("blueprint_library_resolve_dependencies"):
		result["status"] = "unavailable"
		_last_activation_result = result
		_set_message(_t("message_activate_unavailable"), true, true)
		return result
	var raw: Variant = _core.call(
		"blueprint_library_resolve_dependencies",
		_root_resolved,
		str(entry.get("hash", "")),
		PackedStringArray(_active_mods),
		PackedStringArray(_active_packs),
		_game_version()
	)
	if typeof(raw) != TYPE_DICTIONARY:
		result["status"] = "invalid"
		_last_activation_result = result
		_set_message(_t("message_activate_invalid", {"reason": "bridge"}), true, true)
		return result
	var plan: Dictionary = raw
	if not bool(plan.get("ok", false)):
		var code := str(plan.get("error_code", "catalog_failed"))
		result["status"] = "blocked"
		result["blockers"] = [{"code": code, "id": "", "detail": ""}]
		_last_activation_result = result
		_set_message(_t("message_activate_blocked", {"code": code}), true, true)
		return result
	var normalized := _normalize_activation_plan(plan)
	if not bool(normalized.get("ok", false)):
		result["status"] = "invalid"
		_last_activation_result = result
		_set_message(
			_t("message_activate_invalid", {"reason": str(normalized.get("reason", "plan"))}),
			true,
			true
		)
		return result
	var order: Array = normalized["order"]
	var blockers: Array = normalized["blockers"]
	result["requested"] = str(plan.get("requested", ""))
	result["order"] = order
	result["satisfied"] = normalized["satisfied"]
	result["blockers"] = blockers
	if not blockers.is_empty():
		result["status"] = "blocked"
		_last_activation_result = result
		_set_message(
			_t("message_activate_blocked", {
				"code": str((blockers[0] as Dictionary).get("code", "")),
			}),
			true,
			true
		)
		_close_activation_confirm()
		return result
	if order.is_empty():
		result["ok"] = true
		result["status"] = "satisfied"
		_last_activation_result = result
		_set_message(_t("message_activate_satisfied"), false)
		_close_activation_confirm()
		return result
	result["ok"] = true
	result["status"] = "confirm"
	_last_activation_result = result
	_activation_pending = {"order": order, "satisfied": result["satisfied"]}
	_open_activation_confirm(order, result["satisfied"])
	return result


## Validate the bridge plan before trusting it. Any wrong type or malformed id
## fails the whole plan; nothing is partially activated.
func _normalize_activation_plan(plan: Dictionary) -> Dictionary:
	var order: Array = []
	var raw_order: Variant = plan.get("order", [])
	if typeof(raw_order) != TYPE_ARRAY:
		return {"ok": false, "reason": "order"}
	for raw in raw_order:
		if typeof(raw) != TYPE_DICTIONARY:
			return {"ok": false, "reason": "order"}
		var item: Dictionary = raw
		var id := str(item.get("id", ""))
		var hash := MpPlacementUi.canonical_hash(str(item.get("hash", "")))
		if id.is_empty() or id.length() > 128 or id.contains(" ") or hash.is_empty():
			return {"ok": false, "reason": "order"}
		var kinds: Array = []
		var raw_kinds: Variant = item.get("kinds", [])
		if typeof(raw_kinds) != TYPE_ARRAY:
			return {"ok": false, "reason": "kinds"}
		for kind in raw_kinds:
			var text := str(kind)
			if text == "mod":
				kinds.append("mod")
			elif text == "resource pack" or text == "resource_pack":
				kinds.append("resource_pack")
			else:
				return {"ok": false, "reason": "kinds"}
		order.append({"id": id, "hash": hash, "kinds": kinds})
	var satisfied: Array = []
	var raw_satisfied: Variant = plan.get("satisfied", [])
	if typeof(raw_satisfied) != TYPE_ARRAY:
		return {"ok": false, "reason": "satisfied"}
	for raw in raw_satisfied:
		var id := str(raw)
		if id.is_empty() or id.length() > 128:
			return {"ok": false, "reason": "satisfied"}
		satisfied.append(id)
	var blockers: Array = []
	var raw_blockers: Variant = plan.get("blockers", [])
	if typeof(raw_blockers) != TYPE_ARRAY:
		return {"ok": false, "reason": "blockers"}
	for raw in raw_blockers:
		if typeof(raw) != TYPE_DICTIONARY:
			return {"ok": false, "reason": "blockers"}
		var blocker: Dictionary = raw
		var code := str(blocker.get("code", ""))
		if code.is_empty() or code.length() > 64 or code.contains(" "):
			return {"ok": false, "reason": "blockers"}
		blockers.append({
			"code": code,
			"id": str(blocker.get("id", "")),
			"detail": str(blocker.get("detail", "")),
		})
	return {
		"ok": true,
		"reason": "",
		"order": order,
		"satisfied": satisfied,
		"blockers": blockers,
	}


func _activation_confirmation_text(order: Array, satisfied: Array) -> String:
	var lines := PackedStringArray([
		_t("activate_confirm_heading", {"count": _i18n.format_int(order.size())}),
	])
	var index := 1
	for raw in order:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var item: Dictionary = raw
		lines.append(_t("activate_confirm_line", {
			"index": _i18n.format_int(index),
			"id": str(item.get("id", "")),
			"hash": _short_hash(str(item.get("hash", ""))),
		}))
		index += 1
	if not satisfied.is_empty():
		var ids := PackedStringArray()
		for raw in satisfied:
			ids.append(str(raw))
		lines.append(_t("activate_confirm_satisfied", {"ids": ", ".join(ids)}))
	lines.append(_t("activate_confirm_note"))
	return "\n".join(lines)


## Reveal the confirmation with a short fade. Reduced motion (or a headless
## context with no motion) settles it in one frame and creates no Tween.
func _open_activation_confirm(order: Array, satisfied: Array) -> void:
	if _activation_confirm == null:
		return
	_activation_confirm_label.text = _activation_confirmation_text(order, satisfied)
	var seconds := UiMotion.duration(ACTIVATION_FADE_SECONDS)
	_activation_instant = seconds <= 0.0
	_activation_confirm.visible = true
	if _activation_instant:
		_activation_confirm.modulate.a = 1.0
		_activation_tween = null
	else:
		_activation_tween = UiMotion.fade_in(_activation_confirm, ACTIVATION_FADE_SECONDS)
	if _activation_ok_button != null:
		_activation_ok_button.grab_focus()
	_refresh_accessibility()


func _close_activation_confirm() -> void:
	if _activation_confirm == null:
		return
	UiMotion.cancel(_activation_tween, _activation_confirm, 1.0)
	_activation_tween = null
	_activation_confirm.visible = false
	var had_confirm_focus := (
		(_activation_ok_button != null and _activation_ok_button.has_focus())
		or (_activation_cancel_button != null and _activation_cancel_button.has_focus())
	)
	if had_confirm_focus and _activation_button != null and _activation_button.visible:
		_activation_button.grab_focus()


## Commit the pending plan in dependency order. Already-recorded ids are
## reported, not duplicated, so a repeated activation keeps the set unchanged.
func confirm_dependency_activation() -> Dictionary:
	var result := {"ok": false, "status": "none", "activated": []}
	if _activation_pending.is_empty():
		return result
	var activated: Array = []
	for raw in _activation_pending.get("order", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var item: Dictionary = raw
		var id := str(item.get("id", ""))
		if id.is_empty():
			continue
		var kinds: Array = item.get("kinds", [])
		if kinds.is_empty() or kinds.has("mod"):
			_append_unique(_active_mods, id)
		if kinds.has("resource_pack"):
			_append_unique(_active_packs, id)
		activated.append(id)
	_activation_commits += 1
	_activation_pending = {}
	_close_activation_confirm()
	_refresh()
	_set_message(
		_t("message_activate_done", {"count": _i18n.format_int(activated.size())}),
		false
	)
	result["ok"] = true
	result["status"] = "activated"
	result["activated"] = activated
	_last_activation_result = result
	return result


## Cancel the pending plan. The session activation set is never touched.
func cancel_dependency_activation(report := true) -> Dictionary:
	var had_plan := not _activation_pending.is_empty()
	if had_plan:
		_activation_cancels += 1
	_activation_pending = {}
	_close_activation_confirm()
	if report and had_plan:
		_set_message(_t("message_activate_cancelled"), false)
	return {"ok": true, "status": "cancelled" if had_plan else "none"}


func _append_unique(values: Array, value: String) -> void:
	if not values.has(value):
		values.append(value)
		values.sort()


## Shared action-order ring: Copy hash, Copy details, Activate dependencies,
## Export TSV (only the visible, enabled actions). Used by D-pad/keyboard
## navigation and focus neighbors; mirrored in RTL through the layout direction.
func _action_controls() -> Array:
	var ring: Array = []
	if _copy_button != null and _copy_button.visible and not _copy_button.disabled:
		ring.append("hash")
	if _copy_details_button != null and _copy_details_button.visible and not _copy_details_button.disabled:
		ring.append("details")
	if _activation_button != null and _activation_button.visible and not _activation_button.disabled:
		ring.append("activate")
	if _export_button != null and _export_button.visible and not _export_button.disabled:
		ring.append("export")
	return ring


func _action_control(kind: String) -> Control:
	match kind:
		"hash":
			return _copy_button
		"details":
			return _copy_details_button
		"activate":
			return _activation_button
		"export":
			return _export_button
		_:
			return null


func _update_action_neighbors() -> void:
	var ring := _action_controls()
	if ring.is_empty():
		return
	for index in range(ring.size()):
		var current := _action_control(str(ring[index]))
		if current == null:
			continue
		var prev_control := _action_control(str(ring[posmod(index - 1, ring.size())]))
		var next_control := _action_control(str(ring[posmod(index + 1, ring.size())]))
		if prev_control == null or next_control == null:
			continue
		current.focus_neighbor_left = current.get_path_to(
			prev_control if not is_layout_rtl() else next_control
		)
		current.focus_neighbor_right = current.get_path_to(
			next_control if not is_layout_rtl() else prev_control
		)


func _focus_action(kind: String) -> bool:
	var control := _action_control(kind)
	if control == null or not control.visible:
		return false
	if control is BaseButton and (control as BaseButton).disabled:
		return false
	if control.focus_mode == Control.FOCUS_NONE:
		return false
	control.grab_focus()
	return control.has_focus()


func export_columns() -> Array:
	return [
		_t("export_col_hash"),
		_t("export_col_short_hash"),
		_t("export_col_name"),
		_t("export_col_id"),
		_t("export_col_bytes"),
		_t("export_col_footprint"),
		_t("export_col_bounds"),
		_t("export_col_dependencies"),
		_t("export_col_ready"),
		_t("export_col_blockers"),
		_t("export_col_adds"),
		_t("export_col_preview"),
		_t("export_col_modified"),
		_t("export_col_missing"),
	]


func _export_entry_before(left: Dictionary, right: Dictionary) -> bool:
	var left_hash := str(left.get("hash", ""))
	var right_hash := str(right.get("hash", ""))
	if left_hash != right_hash:
		return left_hash < right_hash
	var left_id := str(left.get("id", ""))
	var right_id := str(right.get("id", ""))
	if left_id != right_id:
		return left_id < right_id
	return str(left.get("name", "")) < str(right.get("name", ""))


## Any modeled package in the catalog, sorted by full hash; never filtered,
## never limited by the visible/gallery row set.
func export_rows() -> Array:
	var rows: Array = []
	if not _export_has_model():
		return rows
	var ordered: Array = _entries.duplicate()
	ordered.sort_custom(_export_entry_before)
	for raw in ordered:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		rows.append(_export_row_for_entry(raw))
	return rows


func _valid_export_hash(entry: Dictionary) -> String:
	if not entry.has("hash"):
		return ""
	var raw = entry.get("hash")
	if typeof(raw) != TYPE_STRING:
		return ""
	var hash := str(raw).strip_edges()
	if not hash.begins_with(MpPlacementUi.BLUEPRINT_HASH_PREFIX):
		return ""
	var hex := hash.substr(MpPlacementUi.BLUEPRINT_HASH_PREFIX.length())
	if hex.length() != 64:
		return ""
	for index in range(hex.length()):
		var ch := hex[index]
		if not ((ch >= "0" and ch <= "9") or (ch >= "a" and ch <= "f")):
			return ""
	return hash


func _export_text_cell(entry: Dictionary, key: String, reason_key: String, reasons: PackedStringArray) -> String:
	if not entry.has(key):
		reasons.append(_t(reason_key))
		return NOT_AVAILABLE
	var raw = entry.get(key)
	if typeof(raw) != TYPE_STRING:
		reasons.append(_t(reason_key))
		return NOT_AVAILABLE
	var text := str(raw).strip_edges()
	if text.is_empty():
		reasons.append(_t(reason_key))
		return NOT_AVAILABLE
	return text


func _export_bytes_cell(entry: Dictionary, reasons: PackedStringArray) -> String:
	if not entry.has("bytes"):
		reasons.append(_t("export_reason_bytes"))
		return NOT_AVAILABLE
	var raw = entry.get("bytes")
	if not _finite_number(raw) or float(raw) < 0.0:
		reasons.append(_t("export_reason_bytes"))
		return NOT_AVAILABLE
	return _i18n.format_int(int(raw))


func _export_footprint_cell(entry: Dictionary, reasons: PackedStringArray) -> String:
	var raw = entry.get("footprint_m", null)
	if not (raw is Array) or (raw as Array).size() < 2:
		reasons.append(_t("export_reason_footprint"))
		return NOT_AVAILABLE
	var values: Array = raw
	for index in range(2):
		if not _finite_number(values[index]) or float(values[index]) < 0.0:
			reasons.append(_t("export_reason_footprint"))
			return NOT_AVAILABLE
	return "%s × %s m" % [
		_i18n.format_float(float(values[0]), 1),
		_i18n.format_float(float(values[1]), 1),
	]


func _export_bounds_cell(entry: Dictionary, reasons: PackedStringArray) -> String:
	var raw = entry.get("bounds_m", null)
	if not (raw is Array) or (raw as Array).size() < 3:
		reasons.append(_t("export_reason_bounds"))
		return NOT_AVAILABLE
	var values: Array = raw
	for index in range(3):
		if not _finite_number(values[index]) or float(values[index]) < 0.0:
			reasons.append(_t("export_reason_bounds"))
			return NOT_AVAILABLE
	return "%s × %s × %s m" % [
		_i18n.format_float(float(values[0]), 1),
		_i18n.format_float(float(values[1]), 1),
		_i18n.format_float(float(values[2]), 1),
	]


func _export_dependencies_cell(entry: Dictionary, reasons: PackedStringArray) -> String:
	if not entry.has("dependencies") or not (entry.get("dependencies") is Array):
		reasons.append(_t("export_reason_dependencies"))
		return NOT_AVAILABLE
	var declared: Array = entry.get("dependencies")
	if declared.is_empty():
		return _t("export_none")
	var parts := PackedStringArray()
	for raw in declared:
		if typeof(raw) != TYPE_DICTIONARY:
			reasons.append(_t("export_reason_dependency_entry"))
			return NOT_AVAILABLE
		var dependency: Dictionary = raw
		if not dependency.has("id") or typeof(dependency.get("id")) != TYPE_STRING:
			reasons.append(_t("export_reason_dependency_entry"))
			return NOT_AVAILABLE
		var dependency_id := str(dependency.get("id")).strip_edges()
		if dependency_id.is_empty():
			reasons.append(_t("export_reason_dependency_entry"))
			return NOT_AVAILABLE
		if not dependency.has("present") or typeof(dependency.get("present")) != TYPE_BOOL:
			reasons.append(_t("export_reason_dependency_entry"))
			return NOT_AVAILABLE
		if dependency.has("kind") and typeof(dependency.get("kind")) != TYPE_STRING:
			reasons.append(_t("export_reason_dependency_entry"))
			return NOT_AVAILABLE
		if str(dependency.get("kind", "mod")) == "resource_pack":
			dependency_id = "pack:" + dependency_id
		parts.append(_t(
			"export_dep_present" if bool(dependency.get("present", false))
			else "export_dep_missing",
			{"id": dependency_id}
		))
	return "; ".join(parts)


func _export_ready_cell(entry: Dictionary, reasons: PackedStringArray) -> String:
	if not entry.has("preview_would_load") or typeof(entry.get("preview_would_load")) != TYPE_BOOL:
		reasons.append(_t("export_reason_ready"))
		return NOT_AVAILABLE
	return _t("export_ready" if bool(entry.get("preview_would_load")) else "export_blocked")


func _export_blockers_cell(entry: Dictionary, reasons: PackedStringArray) -> String:
	if not entry.has("preview_blockers") or not (entry.get("preview_blockers") is Array):
		reasons.append(_t("export_reason_blockers"))
		return NOT_AVAILABLE
	var blockers: Array = entry.get("preview_blockers")
	if blockers.is_empty():
		return _t("export_none")
	var parts := PackedStringArray()
	for raw in blockers:
		if typeof(raw) != TYPE_DICTIONARY:
			reasons.append(_t("export_reason_blocker_entry"))
			return NOT_AVAILABLE
		var blocker: Dictionary = raw
		if not blocker.has("code") or typeof(blocker.get("code")) != TYPE_STRING:
			reasons.append(_t("export_reason_blocker_entry"))
			return NOT_AVAILABLE
		var code := str(blocker.get("code")).strip_edges()
		if code.is_empty():
			reasons.append(_t("export_reason_blocker_entry"))
			return NOT_AVAILABLE
		var blocker_id := ""
		if blocker.has("id"):
			if typeof(blocker.get("id")) != TYPE_STRING:
				reasons.append(_t("export_reason_blocker_entry"))
				return NOT_AVAILABLE
			blocker_id = str(blocker.get("id")).strip_edges()
		if blocker_id.is_empty():
			parts.append(code)
		else:
			parts.append(_t("export_blocker_line", {"id": blocker_id, "code": code}))
	return "; ".join(parts)


func _export_adds_cell(entry: Dictionary, reasons: PackedStringArray) -> String:
	if not entry.has("preview_adds") or not (entry.get("preview_adds") is Array):
		reasons.append(_t("export_reason_adds"))
		return NOT_AVAILABLE
	var adds: Array = entry.get("preview_adds")
	if adds.is_empty():
		return _t("export_none")
	var parts := PackedStringArray()
	for raw in adds:
		if typeof(raw) != TYPE_DICTIONARY:
			reasons.append(_t("export_reason_add_entry"))
			return NOT_AVAILABLE
		var add: Dictionary = raw
		if not add.has("kind") or typeof(add.get("kind")) != TYPE_STRING:
			reasons.append(_t("export_reason_add_entry"))
			return NOT_AVAILABLE
		if not add.has("id") or typeof(add.get("id")) != TYPE_STRING:
			reasons.append(_t("export_reason_add_entry"))
			return NOT_AVAILABLE
		var kind := str(add.get("kind")).strip_edges()
		var add_id := str(add.get("id")).strip_edges()
		if kind.is_empty() or add_id.is_empty():
			reasons.append(_t("export_reason_add_entry"))
			return NOT_AVAILABLE
		parts.append(_t("export_add_line", {"kind": kind, "id": add_id}))
	return "; ".join(parts)


func _export_modified_cell(hash: String, reasons: PackedStringArray) -> String:
	if hash.is_empty():
		reasons.append(_t("export_reason_modified"))
		return NOT_AVAILABLE
	var mtime := int(_mtime_by_hash.get(hash, 0))
	if mtime <= 0:
		reasons.append(_t("export_reason_modified"))
		return NOT_AVAILABLE
	return Time.get_datetime_string_from_unix_time(mtime, false)


func _export_row_for_entry(entry: Dictionary) -> Array:
	var reasons := PackedStringArray()
	var hash := _valid_export_hash(entry)
	var hash_cell := hash
	if hash.is_empty():
		reasons.append(_t("export_reason_hash"))
		hash_cell = NOT_AVAILABLE
	var short_cell := NOT_AVAILABLE
	if hash.is_empty():
		reasons.append(_t("export_reason_short_hash"))
	else:
		short_cell = _short_hash(hash)
	var name_cell := _export_text_cell(entry, "name", "export_reason_name", reasons)
	var id_cell := _export_text_cell(entry, "id", "export_reason_id", reasons)
	var bytes_cell := _export_bytes_cell(entry, reasons)
	var footprint_cell := _export_footprint_cell(entry, reasons)
	var bounds_cell := _export_bounds_cell(entry, reasons)
	var deps_cell := _export_dependencies_cell(entry, reasons)
	var ready_cell := _export_ready_cell(entry, reasons)
	var blockers_cell := _export_blockers_cell(entry, reasons)
	var adds_cell := _export_adds_cell(entry, reasons)
	var preview_cell := NOT_AVAILABLE
	if hash.is_empty():
		reasons.append(_t("export_reason_preview"))
	else:
		var preview := _thumbnail_for(hash)
		preview_cell = _t(
			"preview_loaded" if bool(preview.get("ok", false)) else "preview_none"
		)
	var modified_cell := _export_modified_cell(hash, reasons)
	return [
		hash_cell,
		short_cell,
		name_cell,
		id_cell,
		bytes_cell,
		footprint_cell,
		bounds_cell,
		deps_cell,
		ready_cell,
		blockers_cell,
		adds_cell,
		preview_cell,
		modified_cell,
		"; ".join(reasons),
	]


func _export_total_bytes() -> int:
	var total := 0
	for raw in _entries:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = raw
		if not entry.has("bytes"):
			continue
		var bytes = entry.get("bytes")
		if not _finite_number(bytes) or float(bytes) < 0.0:
			continue
		total += int(bytes)
	return total


func _export_summary_lines() -> PackedStringArray:
	var lines := PackedStringArray()
	var rows := export_rows().size()
	var checksum := _checksum if not _checksum.is_empty() else NOT_AVAILABLE
	lines.append(_t("export_summary", {
		"count": _i18n.format_int(rows),
		"bytes": _i18n.format_int(_export_total_bytes()),
		"checksum": checksum,
	}))
	lines.append(_t("export_scope", {"rows": _i18n.format_int(rows)}))
	return lines


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes
## with standard doubled-quote escaping so column shape survives round trips.
func tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
	):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else NOT_AVAILABLE
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func export_text() -> String:
	if not _export_has_model():
		return ""
	var lines := PackedStringArray()
	for line in _export_summary_lines():
		lines.append("# " + line)
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _export_has_model():
		return false
	var rows := export_rows()
	if rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


## Export the full modeled blueprint catalog as deterministic localized TSV.
## Writes through a `.tmp` sibling plus rename so a partial file never appears
## under the final name; directory targets receive the default filename.
## Empty/error/unloaded/oversized catalogs refuse before any filesystem write,
## and failed writes remove their temp file without touching the final file.
func export_library(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	if not _export_has_model():
		var status := "unavailable"
		var reason := _error if not _ok and not _error.is_empty() else "closed"
		if _ok and _entries.is_empty():
			status = "empty"
			reason = "empty"
		result["status"] = status
		result["error"] = reason
		_last_export_result = result
		_set_message(
			_t("message_export_empty") if status == "empty"
			else _t("message_export_unavailable"),
			false
		)
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		_set_message(_t("message_export_too_large"), false)
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
	if make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
		fail_reason = "mkdir_failed"
	else:
		var tmp_path := abs_path + ".tmp"
		var file := FileAccess.open(tmp_path, FileAccess.WRITE)
		if file == null:
			fail_reason = "open_failed"
		else:
			file.store_string(content)
			file.flush()
			var write_error := file.get_error()
			file.close()
			if write_error != OK:
				fail_reason = "write_failed"
				DirAccess.remove_absolute(tmp_path)
			elif DirAccess.rename_absolute(tmp_path, abs_path) != OK:
				fail_reason = "rename_failed"
				DirAccess.remove_absolute(tmp_path)
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["error"] = fail_reason
		_last_export_result = result
		_set_message(_t("message_export_failed", {"reason": fail_reason}), false)
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_last_export_path = abs_path
	_last_exported_text = content
	_last_export_result = result
	_set_message(_t("message_exported", {
		"rows": _i18n.format_int(rows),
		"file": abs_path.get_file(),
	}), false)
	return result


## Show the 128px preview for the selected hash, or an explicit no-preview
## state. The texture comes from the per-refresh cache, so selecting a row
## never re-decodes an image the list already looked up.
func _apply_preview(hash: String) -> void:
	if _preview_rect == null:
		return
	var preview := _thumbnail_for(hash)
	if bool(preview.get("ok", false)):
		_preview_rect.texture = preview["texture"]
		_preview_state_label.text = _t("preview_loaded")
		_preview_state_label.add_theme_color_override("font_color", TEXT_COLOR)
	else:
		_preview_rect.texture = null
		_preview_state_label.text = _t("preview_none")
		_preview_state_label.add_theme_color_override("font_color", MUTED_COLOR)


func _update_summary() -> void:
	if _summary_label == null:
		return
	if _ok:
		var visible := _visible_entries()
		var text := ""
		if _filter_text.strip_edges().is_empty():
			text = _t("summary", {
				"count": _i18n.format_int(_count),
				"bytes": _i18n.format_int(_total_bytes),
				"checksum": _checksum if not _checksum.is_empty() else "—",
			})
		else:
			var visible_bytes := 0
			for entry in visible:
				visible_bytes += int(entry.get("bytes", 0))
			text = _t("summary_filtered", {
				"visible": _i18n.format_int(visible.size()),
				"count": _i18n.format_int(_count),
				"bytes": _i18n.format_int(visible_bytes),
				"checksum": _checksum if not _checksum.is_empty() else "—",
			})
		if _skipped > 0:
			text += " · " + _t("summary_skipped", {
				"skipped": _i18n.format_int(_skipped),
			})
		_summary_label.text = text
		_summary_label.add_theme_color_override("font_color", TEXT_COLOR)
	else:
		_summary_label.text = _t("summary_error", {"code": _error})
		_summary_label.add_theme_color_override("font_color", ERROR_COLOR)
	_refresh_accessibility()


## Status line: library state with no filter, or the visible/total split while
## the filter is active.
func _update_message() -> void:
	if not _ok:
		return
	if _filter_text.strip_edges().is_empty():
		if _entries.is_empty():
			_set_message(_t("message_empty"), false)
		else:
			_set_message(
				_t("message_loaded", {"count": _i18n.format_int(_entry_count)}),
				false
			)
		return
	_set_message(_t("message_filtered", {
		"visible": _i18n.format_int(_visible_entries().size()),
		"count": _i18n.format_int(_count),
	}), false)


func _update_list_state() -> void:
	if _list_state_label == null:
		return
	if not _ok:
		_list_state_label.visible = true
		_list_state_label.text = _t("error", {"code": _error})
		_list_state_label.add_theme_color_override("font_color", ERROR_COLOR)
	elif _entries.is_empty():
		_list_state_label.visible = true
		_list_state_label.text = _t("empty")
		_list_state_label.add_theme_color_override("font_color", MUTED_COLOR)
	elif _visible_entries().is_empty() and not _filter_text.strip_edges().is_empty():
		_list_state_label.visible = true
		_list_state_label.text = _t("empty_filter", {
			"text": _filter_text.strip_edges(),
		})
		_list_state_label.add_theme_color_override("font_color", MUTED_COLOR)
	else:
		_list_state_label.visible = false
		_list_state_label.text = ""
	_refresh_accessibility()


func _set_message(text: String, is_error: bool, polite := false) -> void:
	_message_is_error = is_error
	_message_polite = polite
	if _message_label == null:
		return
	_message_label.text = _bounded_status(text)
	_message_label.add_theme_color_override(
		"font_color", ERROR_COLOR if is_error else OK_COLOR
	)
	_refresh_accessibility()


func _normalized_locale(locale: String) -> String:
	return locale if STRINGS.has(locale) else "en"


# --- Localization ----------------------------------------------------------

func _t(key: String, params = {}) -> String:
	var table: Dictionary = STRINGS.get(_locale, STRINGS["en"])
	var fallback: Dictionary = STRINGS["en"]
	var text := str(table.get(key, fallback.get(key, "!" + key + "!")))
	return _apply_params(text, params)


func _apply_params(text: String, params) -> String:
	var result := text
	if params is Dictionary:
		for key in params:
			result = result.replace("{" + str(key) + "}", str(params[key]))
	return result


func _apply_static_text() -> void:
	_title_label.text = _t("title")
	_subtitle_label.text = _t("subtitle")
	_root_label.text = _t("root_label")
	_root_edit.placeholder_text = _t("root_hint")
	_refresh_button.text = _t("refresh")
	_filter_label.text = _t("filter_label")
	if _sort_label != null:
		_sort_label.text = _t("sort_label")
	_filter_edit.placeholder_text = _t("filter_hint")
	_back_button.text = _t("back")
	_entries_heading.text = _t("entries_heading")
	_entries_hint.text = _t("entries_hint")
	_details_heading.text = _t("details_heading")
	if _copy_button != null:
		_copy_button.text = _t("copy_hash")
	if _copy_details_button != null:
		_copy_details_button.text = _t("copy_details")
	if _export_button != null:
		_export_button.text = _t("export_tsv")
	if _activation_button != null:
		_activation_button.text = _t("activate_deps")
	if _activation_ok_button != null:
		_activation_ok_button.text = _t("activate_confirm_ok")
	if _activation_cancel_button != null:
		_activation_cancel_button.text = _t("activate_confirm_cancel")
	if activation_confirmation_open() and not _activation_pending.is_empty():
		_activation_confirm_label.text = _activation_confirmation_text(
			_activation_pending.get("order", []),
			_activation_pending.get("satisfied", [])
		)
	_keys_hint_label.text = _t("keys_hint")
	if _view_button != null:
		_view_button.text = _t(
			"mode_list" if _view_mode == VIEW_GALLERY else "mode_gallery"
		)
	_update_current_row()
	_refresh_accessibility()


## Mirror/unmirror the full-rect browser root through the shared direction
## helper. Containers, the action row, buttons, and wrapped labels inherit it.
func apply_direction(direction: String) -> void:
	UiDirection.apply_root(self, direction)
	_update_action_neighbors()


func _apply_direction() -> void:
	apply_direction(str(_i18n.direction()) if _i18n != null else "ltr")


func _set_locale(locale: String) -> void:
	_locale = _normalized_locale(locale)
	_i18n.set_locale(_locale)
	_apply_direction()
	_apply_static_text()
	_refresh()


# --- UI callbacks ----------------------------------------------------------

func _on_refresh_pressed() -> void:
	_refresh()


func _on_back_pressed() -> void:
	_leave()


func _on_copy_pressed() -> void:
	copy_selected_hash()


func _on_copy_details_pressed() -> void:
	copy_selected_details()


## Leave the browser: return to the main menu when it opened us, otherwise
## quit as a standalone developer scene.
func back_target() -> String:
	return "res://main_menu.tscn" if AppState.blueprint_browser_return else ""


func _leave() -> void:
	_leave_requests += 1
	# The headless smokes assert the two-step Esc contract without changing
	# scenes or quitting the tree.
	if smoke_mode or dependency_smoke_mode:
		return
	var target := back_target()
	AppState.blueprint_browser_return = false
	if target.is_empty():
		get_tree().quit(0)
		return
	var error := get_tree().change_scene_to_file(target)
	if error != OK:
		push_error("blueprint_browser: could not return to the menu (error %d)" % error)
		get_tree().quit(1)


func _on_list_selected(index: int) -> void:
	_select_hash(str(_list.get_item_metadata(index)))


func _input(event: InputEvent) -> void:
	if smoke_mode or dependency_smoke_mode or test_mode:
		return
	if UiFocus.has_text_input_focus(self):
		return
	if _handle_key_event(event):
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if smoke_mode or dependency_smoke_mode or test_mode:
		return
	if UiFocus.has_text_input_focus(self):
		return
	if _handle_key_event(event):
		get_viewport().set_input_as_handled()


## One keyboard contract for the filter and the list. Returns true when the
## event was consumed. Smoke tests call this directly with synthetic keys.
func _handle_key_event(event: InputEvent) -> bool:
	if not (event is InputEventKey):
		return false
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return false
	var details_focused := (
		_copy_details_button != null
		and _copy_details_button.visible
		and not _copy_details_button.disabled
		and _copy_details_button.has_focus()
	)
	var hash_focused := (
		_copy_button != null
		and not _copy_button.disabled
		and _copy_button.has_focus()
	)
	var export_focused := (
		_export_button != null
		and _export_button.visible
		and not _export_button.disabled
		and _export_button.has_focus()
	)
	var activate_focused := (
		_activation_button != null
		and _activation_button.visible
		and not _activation_button.disabled
		and _activation_button.has_focus()
	)
	var confirm_ok_focused := (
		_activation_ok_button != null
		and _activation_ok_button.visible
		and _activation_ok_button.has_focus()
	)
	var confirm_cancel_focused := (
		_activation_cancel_button != null
		and _activation_cancel_button.visible
		and _activation_cancel_button.has_focus()
	)
	if (
		details_focused
		or hash_focused
		or export_focused
		or activate_focused
		or confirm_ok_focused
		or confirm_cancel_focused
	):
		if key.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			if confirm_ok_focused:
				confirm_dependency_activation()
			elif confirm_cancel_focused:
				cancel_dependency_activation()
			elif activate_focused:
				request_dependency_activation()
			elif details_focused:
				copy_selected_details()
			elif export_focused:
				export_library()
			else:
				copy_selected_hash()
			return true
		if (
			key.keycode == KEY_A
			and not key.ctrl_pressed
			and not key.alt_pressed
			and not key.meta_pressed
		):
			if confirm_ok_focused:
				confirm_dependency_activation()
			elif confirm_cancel_focused:
				cancel_dependency_activation()
			elif activate_focused:
				request_dependency_activation()
			elif details_focused:
				copy_selected_details()
			elif export_focused:
				export_library()
			else:
				copy_selected_hash()
			return true
	# An open activation confirmation owns Escape: it closes the dialog and
	# never leaves the browser or clears the filter.
	if key.keycode == KEY_ESCAPE and activation_confirmation_open():
		cancel_dependency_activation()
		return true
	# Tab cycles the two confirmation actions while they own focus.
	if (
		key.keycode == KEY_TAB
		and activation_confirmation_open()
		and (confirm_ok_focused or confirm_cancel_focused)
	):
		if confirm_ok_focused:
			_activation_cancel_button.grab_focus()
		else:
			_activation_ok_button.grab_focus()
		return true
	if _focus_region == FOCUS_FILTER:
		if key.keycode == KEY_ESCAPE:
			if not _filter_text.strip_edges().is_empty():
				_set_filter("")
			else:
				_leave()
			return true
		if key.keycode == KEY_TAB:
			_focus_list()
			return true
		if key.keycode == KEY_DOWN:
			_focus_list()
			_move_selection(1)
			return true
		if key.keycode == KEY_UP:
			_focus_list()
			_move_selection(-1)
			return true
		return false
	match key.keycode:
		KEY_ESCAPE:
			_leave()
		KEY_TAB:
			_focus_filter()
		KEY_UP:
			_move_selection(-1)
		KEY_DOWN:
			_move_selection(1)
		KEY_HOME:
			_move_selection_to(0)
		KEY_END:
			_move_selection_to(-1)
		KEY_ENTER, KEY_KP_ENTER:
			_set_message(_t("message_readonly"), false)
		KEY_Y:
			copy_selected_hash()
		KEY_G:
			_toggle_view_mode()
		KEY_C:
			# Ctrl+C copies the hash; Ctrl+Shift+C copies the details summary.
			# A bare C stays unbound so it can never collide with a future
			# single-letter shortcut.
			if not key.ctrl_pressed:
				return false
			if key.shift_pressed:
				copy_selected_details()
			else:
				copy_selected_hash()
		_:
			return false
	return true


## Gamepad action seam matching the world panels: A activates the focused
## action, Left/Right walks the visible action ring (Copy hash, Copy details,
## Activate dependencies, Export TSV) with RTL mirroring, and B cancels an open
## activation confirmation. Other focus regions fall through to Godot's
## built-in focus navigation.
func handle_pad(action: String) -> bool:
	if action == "ui_cancel" and activation_confirmation_open():
		cancel_dependency_activation()
		return true
	var focused_kind := ""
	if (
		_activation_ok_button != null
		and _activation_ok_button.visible
		and _activation_ok_button.has_focus()
	):
		focused_kind = "activate_ok"
	elif (
		_activation_cancel_button != null
		and _activation_cancel_button.visible
		and _activation_cancel_button.has_focus()
	):
		focused_kind = "activate_cancel"
	elif (
		_activation_button != null
		and _activation_button.visible
		and not _activation_button.disabled
		and _activation_button.has_focus()
	):
		focused_kind = "activate"
	elif (
		_copy_details_button != null
		and _copy_details_button.visible
		and not _copy_details_button.disabled
		and _copy_details_button.has_focus()
	):
		focused_kind = "details"
	elif (
		_copy_button != null
		and not _copy_button.disabled
		and _copy_button.has_focus()
	):
		focused_kind = "hash"
	elif (
		_export_button != null
		and _export_button.visible
		and not _export_button.disabled
		and _export_button.has_focus()
	):
		focused_kind = "export"
	if focused_kind.is_empty():
		return false
	match action:
		"ui_accept":
			match focused_kind:
				"activate_ok":
					confirm_dependency_activation()
				"activate_cancel":
					cancel_dependency_activation()
				"activate":
					request_dependency_activation()
				"details":
					copy_selected_details()
				"export":
					export_library()
				_:
					copy_selected_hash()
			return true
		"ui_left", "ui_right":
			var ring := _action_controls()
			if ring.size() <= 1:
				return false
			var step := -1 if action == "ui_left" else 1
			if is_layout_rtl():
				step = -step
			var index := ring.find(focused_kind)
			if index < 0:
				return false
			return _focus_action(str(ring[posmod(index + step, ring.size())]))
		_:
			return false


func _visible_count() -> int:
	return _visible_entries().size()


func _move_selection(delta: int) -> void:
	var count := _visible_count()
	if count == 0:
		return
	var index := _selected_visible_index()
	if index < 0:
		index = 0 if delta >= 0 else count - 1
	else:
		index = posmod(index + delta, count)
	_select_visible_index(index)


func _move_selection_to(index: int) -> void:
	var count := _visible_count()
	if count == 0:
		return
	_select_visible_index(count - 1 if index < 0 else mini(index, count - 1))


func _select_visible_index(index: int) -> void:
	var visible := _visible_entries()
	if index < 0 or index >= visible.size():
		return
	var entry: Dictionary = visible[index]
	var hash := str(entry.get("hash", ""))
	_select_hash(hash)
	for row in range(_list.item_count):
		if str(_list.get_item_metadata(row)) == hash:
			_list.select(row)
			_list.ensure_current_is_visible()
			break


func _apply_initial_focus() -> void:
	if _filter_edit == null:
		return
	_set_focus_region(FOCUS_LIST)
	_filter_edit.release_focus()
	if _list != null:
		_list.grab_focus()


func _focus_filter() -> void:
	if _filter_edit == null:
		return
	_set_focus_region(FOCUS_FILTER)
	_filter_edit.grab_focus()


func _focus_list() -> void:
	if _list == null:
		return
	_set_focus_region(FOCUS_LIST)
	_filter_edit.release_focus()
	if _view_mode == VIEW_GALLERY and _gallery_cards.has(_selected_hash):
		var card: Button = _gallery_cards[_selected_hash]
		if is_instance_valid(card):
			card.grab_focus()
			return
	_list.grab_focus()


func _set_focus_region(region: String) -> void:
	_focus_region = region
	if _filter_edit != null:
		_filter_edit.add_theme_color_override(
			"font_color", FOCUS_COLOR if region == FOCUS_FILTER else TEXT_COLOR)
	if _list != null:
		_list.add_theme_color_override(
			"font_selected_color", FOCUS_COLOR if region == FOCUS_LIST else TEXT_COLOR)


# --- Accessibility ---------------------------------------------------------

func _refresh_accessibility() -> void:
	if _title_label == null:
		return
	_set_a11y_text(_title_label, _t("a11y_title_name"), _t("a11y_title_desc"))
	_set_a11y_text(_subtitle_label, _t("a11y_subtitle_name"), _t("a11y_subtitle_desc"))
	if _preview_rect != null:
		_preview_rect.accessibility_name = _bounded_name(_t("a11y_preview_name"))
		_preview_rect.accessibility_description = _bounded(_t("a11y_preview_desc"))
	if _preview_state_label != null:
		_preview_state_label.accessibility_name = _bounded_name(
			_t("a11y_preview_state_name")
		)
		_preview_state_label.accessibility_description = _bounded(
			_t("a11y_preview_state_desc")
		)
	if _root_edit != null:
		_root_edit.accessibility_name = _bounded_name(_t("a11y_root_name"))
		_root_edit.accessibility_description = _bounded(_t("a11y_root_desc"))
	if _refresh_button != null:
		_refresh_button.accessibility_name = _bounded_name(_t("a11y_refresh_name"))
		_refresh_button.accessibility_description = _bounded(
			_t("a11y_refresh_desc")
		)
	if _filter_edit != null:
		_filter_edit.accessibility_name = _bounded_name(_t("a11y_filter_name"))
		_filter_edit.accessibility_description = _bounded(_t("a11y_filter_desc"))
		_filter_label.accessibility_name = _bounded_name(_t("a11y_filter_name"))
		_filter_label.accessibility_description = _bounded(_t("a11y_filter_desc"))
	if _view_button != null:
		_view_button.accessibility_name = _bounded_name(_t(
			"mode_list" if _view_mode == VIEW_GALLERY else "mode_gallery"
		))
		_view_button.accessibility_description = _bounded(_t("gallery_aria"))
	if _gallery != null:
		_gallery.accessibility_name = _bounded_name(_t("gallery_aria"))
		_gallery.accessibility_description = _bounded(_t("a11y_list_desc"))
	if _sort_button != null:
		_sort_button.accessibility_name = _bounded_name(_t("sort_label"))
		_sort_button.accessibility_description = _bounded(
			_t("sort_" + _sort_mode))
	if _current_label != null:
		_current_label.accessibility_name = _bounded_name(_t("a11y_current_name"))
		_current_label.accessibility_description = _bounded(_current_label.text)
		_current_label.accessibility_live = A11Y_LIVE_POLITE
	if _keys_hint_label != null:
		_keys_hint_label.accessibility_name = _bounded_name(_t("a11y_keys_name"))
		_keys_hint_label.accessibility_description = _bounded(_keys_hint_label.text)
	if _list != null:
		_list.accessibility_name = _bounded_name(_t("a11y_list_name"))
		var selected := _find_entry(_selected_hash)
		var list_description := _t("a11y_list_desc")
		if not selected.is_empty():
			list_description = "%s · %s" % [
				str(selected.get("name", "")),
				list_description,
			]
		_list.accessibility_description = _bounded(list_description)
		_list.accessibility_live = A11Y_LIVE_POLITE
	if _back_button != null:
		_back_button.accessibility_name = _bounded_name(_t("a11y_back_name"))
		_back_button.accessibility_description = _bounded(_t("a11y_back_desc"))
	_set_a11y_text(_summary_label, _t("a11y_summary_name"), _t("a11y_summary_desc"))
	_summary_label.accessibility_live = A11Y_LIVE_POLITE
	_set_a11y_text(_details_label, _t("a11y_details_name"), _t("a11y_details_desc"))
	if _copy_button != null:
		_set_a11y_text(
			_copy_button, _t("a11y_copy_name"), _t("a11y_copy_desc")
		)
	if _copy_details_button != null:
		_set_a11y_text(
			_copy_details_button,
			_t("a11y_copy_details_name"),
			_t("a11y_copy_details_desc"),
		)
	if _export_button != null:
		_set_a11y_text(
			_export_button,
			_t("a11y_export_name"),
			_t("a11y_export_desc"),
		)
	if _activation_button != null:
		_set_a11y_text(
			_activation_button,
			_t("a11y_activate_name"),
			_bounded_action(_t("a11y_activate_desc")),
		)
	if _activation_confirm != null:
		_activation_confirm.accessibility_name = _bounded_name(
			_t("a11y_activate_confirm_name")
		)
		_activation_confirm.accessibility_description = _bounded_action(
			_t("a11y_activate_confirm_desc")
		)
	if _activation_ok_button != null:
		_set_a11y_text(
			_activation_ok_button,
			_t("a11y_activate_ok_name"),
			_bounded_action(_t("a11y_activate_ok_desc")),
		)
	if _activation_cancel_button != null:
		_set_a11y_text(
			_activation_cancel_button,
			_t("a11y_activate_cancel_name"),
			_bounded_action(_t("a11y_activate_cancel_desc")),
		)
	_set_a11y_text(_list_state_label, _t("a11y_state_name"), _t("a11y_state_desc"))
	_list_state_label.accessibility_live = A11Y_LIVE_POLITE
	_set_a11y_text(_message_label, _t("a11y_message_name"), _t("a11y_message_desc"))
	_message_label.accessibility_live = (
		A11Y_LIVE_ASSERTIVE
		if _message_is_error and not _message_polite
		else A11Y_LIVE_POLITE
	)


func _set_a11y_text(control: Control, name: String, description: String) -> void:
	if control == null:
		return
	control.accessibility_name = _bounded_name(name)
	control.accessibility_description = _bounded(description)


func _bounded_name(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= MAX_A11Y_NAME:
		return trimmed
	return trimmed.left(MAX_A11Y_NAME - 1).strip_edges() + "…"


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= MAX_A11Y_DESCRIPTION:
		return trimmed
	return trimmed.left(MAX_A11Y_DESCRIPTION - 1).strip_edges() + "…"


## Action descriptions share the 120-character name budget, so a
## pseudo-expanded label can never exceed the documented bound.
func _bounded_action(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= MAX_A11Y_NAME:
		return trimmed
	return trimmed.left(MAX_A11Y_NAME - 1).strip_edges() + "…"


func _bounded_status(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= MAX_STATUS_LENGTH:
		return trimmed
	return trimmed.left(MAX_STATUS_LENGTH - 1).strip_edges() + "…"


# --- UI construction -------------------------------------------------------

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var background := ColorRect.new()
	background.color = Design.BG
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", Design.SPACE_XL)
	margin.add_theme_constant_override("margin_top", Design.SPACE_L)
	margin.add_theme_constant_override("margin_right", Design.SPACE_XL)
	margin.add_theme_constant_override("margin_bottom", Design.SPACE_L)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", Design.SPACE_S)
	margin.add_child(root)

	_title_label = Label.new()
	_title_label.add_theme_font_size_override("font_size", Design.TYPE_DISPLAY)
	root.add_child(_title_label)

	_subtitle_label = Label.new()
	_subtitle_label.add_theme_color_override("font_color", MUTED_COLOR)
	_subtitle_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_subtitle_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_subtitle_label)

	root.add_child(_build_toolbar())

	_summary_label = Label.new()
	_summary_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_summary_label)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", Design.SPACE_L)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(columns)
	columns.add_child(_build_list_panel())
	columns.add_child(_build_details_panel())

	_message_label = Label.new()
	_message_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_message_label)


func _build_toolbar() -> Control:
	var panel := PanelContainer.new()
	Design.apply_panel(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)

	_root_label = Label.new()
	row.add_child(_root_label)

	_root_edit = LineEdit.new()
	_root_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_root_edit.add_theme_stylebox_override("normal", Design.input())
	_root_edit.add_theme_stylebox_override("focus", Design.input_focus())
	_root_edit.text_submitted.connect(_on_root_submitted)
	row.add_child(_root_edit)

	_refresh_button = Button.new()
	_refresh_button.pressed.connect(_on_refresh_pressed)
	row.add_child(_refresh_button)

	_back_button = Button.new()
	_back_button.pressed.connect(_on_back_pressed)
	row.add_child(_back_button)

	var filter_row := HBoxContainer.new()
	filter_row.add_theme_constant_override("separation", 8)
	_filter_row = filter_row
	box.add_child(filter_row)

	_filter_label = Label.new()
	filter_row.add_child(_filter_label)

	_filter_edit = LineEdit.new()
	_filter_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_filter_edit.add_theme_stylebox_override("normal", Design.input())
	_filter_edit.add_theme_stylebox_override("focus", Design.input_focus())
	_filter_edit.text_changed.connect(_on_filter_changed)
	_filter_edit.gui_input.connect(_on_filter_gui_input)
	filter_row.add_child(_filter_edit)

	_sort_label = Label.new()
	filter_row.add_child(_sort_label)
	_sort_button = OptionButton.new()
	_sort_button.name = "SortMode"
	for mode in SORT_MODES:
		_sort_button.add_item(_t("sort_" + str(mode)))
	_sort_button.item_selected.connect(_on_sort_selected)
	filter_row.add_child(_sort_button)
	_view_button = Button.new()
	_view_button.name = "ViewMode"
	_view_button.toggle_mode = true
	_view_button.toggled.connect(_on_view_toggled)
	filter_row.add_child(_view_button)
	return panel


func _build_list_panel() -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(620.0, 0.0)
	Design.apply_panel(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", Design.SPACE_S)
	panel.add_child(box)

	_entries_heading = Label.new()
	_entries_heading.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	box.add_child(_entries_heading)

	_entries_hint = Label.new()
	_entries_hint.add_theme_color_override("font_color", MUTED_COLOR)
	_entries_hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_entries_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_entries_hint)

	_list_state_label = Label.new()
	_list_state_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_list_state_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_list_state_label)

	_current_label = Label.new()
	_current_label.add_theme_color_override("font_color", FOCUS_COLOR)
	_current_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_current_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_current_label)

	_list = ItemList.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.add_theme_stylebox_override("focus", Design.focus_ring(Design.RADIUS_CARD))
	_list.add_theme_stylebox_override("hovered", Design.row_style(Design.ROW_HOVER))
	_list.add_theme_stylebox_override("selected", Design.row_style(Design.ROW_SELECTED))
	_list.add_theme_stylebox_override("selected_focus", Design.row_style(Design.ROW_FOCUS))
	_list.add_theme_color_override("font_color", TEXT_COLOR)
	_list.add_theme_color_override("font_selected_color", TEXT_COLOR)
	_list.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_list.item_selected.connect(_on_list_selected)
	_list.focus_mode = Control.FOCUS_ALL
	box.add_child(_list)

	# Gallery mode: the same visible entries as focusable thumbnail cards. The
	# scroll wrapper shares the list's slot, so only one is visible at a time.
	_gallery_scroll = ScrollContainer.new()
	_gallery_scroll.name = "GalleryScroll"
	_gallery_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gallery_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_gallery_scroll.visible = false
	box.add_child(_gallery_scroll)
	_gallery = GridContainer.new()
	_gallery.name = "Gallery"
	_gallery.columns = GALLERY_COLUMNS
	_gallery.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gallery.add_theme_constant_override("h_separation", 10)
	_gallery.add_theme_constant_override("v_separation", 10)
	_gallery_scroll.add_child(_gallery)

	_keys_hint_label = Label.new()
	_keys_hint_label.add_theme_color_override("font_color", MUTED_COLOR)
	_keys_hint_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_keys_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_keys_hint_label)
	_list_panel = panel
	return panel


func _build_details_panel() -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(360.0, 0.0)
	Design.apply_panel(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", Design.SPACE_S)
	panel.add_child(box)

	_details_heading = Label.new()
	_details_heading.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	box.add_child(_details_heading)

	_preview_rect = TextureRect.new()
	_preview_rect.custom_minimum_size = Vector2(THUMBNAIL_SIZE, THUMBNAIL_SIZE)
	_preview_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_preview_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_rect.accessibility_name = _t("a11y_preview_name")
	_preview_rect.accessibility_description = _bounded(_t("a11y_preview_desc"))
	box.add_child(_preview_rect)

	_preview_state_label = Label.new()
	_preview_state_label.add_theme_color_override("font_color", MUTED_COLOR)
	_preview_state_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_preview_state_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview_state_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_state_label.accessibility_name = _t("a11y_preview_state_name")
	_preview_state_label.accessibility_description = _bounded(
		_t("a11y_preview_state_desc")
	)
	box.add_child(_preview_state_label)

	_details_label = Label.new()
	_details_label.add_theme_color_override("font_color", TEXT_COLOR)
	_details_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_details_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_details_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_details_label)

	var action_row := HBoxContainer.new()
	action_row.name = "Actions"
	action_row.add_theme_constant_override("separation", 8)
	box.add_child(action_row)

	_copy_button = Button.new()
	_copy_button.name = "CopyHash"
	_copy_button.focus_mode = Control.FOCUS_ALL
	_copy_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_copy_button.disabled = true
	_copy_button.pressed.connect(_on_copy_pressed)
	action_row.add_child(_copy_button)

	_copy_details_button = Button.new()
	_copy_details_button.name = "CopyDetails"
	_copy_details_button.focus_mode = Control.FOCUS_ALL
	_copy_details_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_copy_details_button.visible = false
	_copy_details_button.disabled = true
	_copy_details_button.pressed.connect(_on_copy_details_pressed)
	action_row.add_child(_copy_details_button)

	_export_button = Button.new()
	_export_button.name = "ExportTsv"
	_export_button.focus_mode = Control.FOCUS_NONE
	_export_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_export_button.visible = false
	_export_button.disabled = true
	_export_button.pressed.connect(_on_export_pressed)
	action_row.add_child(_export_button)

	_activation_button = Button.new()
	_activation_button.name = "ActivateDependencies"
	_activation_button.focus_mode = Control.FOCUS_NONE
	_activation_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_activation_button.visible = false
	_activation_button.disabled = true
	_activation_button.pressed.connect(_on_activate_pressed)
	action_row.add_child(_activation_button)

	# Inline confirmation instead of a Window: it stays inside the details
	# panel, participates in headless focus/announcement checks, and fades in
	# through UiMotion so Reduced motion applies.
	_activation_confirm = PanelContainer.new()
	_activation_confirm.name = "ActivateConfirm"
	_activation_confirm.visible = false
	Design.apply_panel(_activation_confirm)
	box.add_child(_activation_confirm)
	var confirm_box := VBoxContainer.new()
	confirm_box.add_theme_constant_override("separation", Design.SPACE_S)
	_activation_confirm.add_child(confirm_box)
	_activation_confirm_label = Label.new()
	_activation_confirm_label.name = "Plan"
	_activation_confirm_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_activation_confirm_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	confirm_box.add_child(_activation_confirm_label)
	var confirm_actions := HBoxContainer.new()
	confirm_actions.name = "ConfirmActions"
	confirm_actions.add_theme_constant_override("separation", 8)
	confirm_box.add_child(confirm_actions)
	_activation_cancel_button = Button.new()
	_activation_cancel_button.name = "Cancel"
	_activation_cancel_button.focus_mode = Control.FOCUS_ALL
	_activation_cancel_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_activation_cancel_button.pressed.connect(_on_activate_cancel_pressed)
	confirm_actions.add_child(_activation_cancel_button)
	_activation_ok_button = Button.new()
	_activation_ok_button.name = "Activate"
	_activation_ok_button.focus_mode = Control.FOCUS_ALL
	_activation_ok_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_activation_ok_button.pressed.connect(_on_activate_ok_pressed)
	confirm_actions.add_child(_activation_ok_button)
	_activation_ok_button.focus_neighbor_left = _activation_ok_button.get_path_to(
		_activation_cancel_button
	)
	_activation_cancel_button.focus_neighbor_right = _activation_cancel_button.get_path_to(
		_activation_ok_button
	)

	_copy_button.focus_entered.connect(_on_action_focus_entered)
	_copy_details_button.focus_entered.connect(_on_action_focus_entered)
	_export_button.focus_entered.connect(_on_action_focus_entered)
	_activation_button.focus_entered.connect(_on_action_focus_entered)
	return panel


## Focusing either copy action owns keyboard shortcuts as list-region keys so
## a stale filter region cannot swallow Enter/Space/A or Y/Ctrl+C.
func _on_action_focus_entered() -> void:
	_set_focus_region(FOCUS_LIST)


func _on_root_submitted(_text: String) -> void:
	_refresh()


func _on_sort_selected(index: int) -> void:
	if index < 0 or index >= SORT_MODES.size():
		return
	_sort_mode = str(SORT_MODES[index])
	_rebuild_list()
	_rebuild_gallery()
	_update_summary()
	_update_list_state()
	_update_message()
	_refresh_accessibility()


func _on_filter_changed(text: String) -> void:
	if _filter_updating:
		return
	_filter_text = text
	_apply_filter()


## Esc leaves even while the filter owns focus, so a text field cannot trap
## the user in the browser.
func _on_filter_gui_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo and key.keycode in [KEY_ESCAPE, KEY_TAB, KEY_DOWN, KEY_UP]:
			if _handle_key_event(event):
				get_viewport().set_input_as_handled()


## Rebuild the list and visible counts from the current filter without a disk
## read or a thumbnail decode.
## Smoke/programmatic filter setter. Goes through the same path as typing.
func _set_filter(text: String) -> void:
	_filter_text = text
	_apply_filter()


func _apply_filter() -> void:
	if _filter_edit != null and _filter_edit.text != _filter_text:
		_filter_updating = true
		_filter_edit.text = _filter_text
		_filter_updating = false
	_rebuild_list()
	_rebuild_gallery()
	_update_summary()
	_update_list_state()
	_update_message()
	_refresh_accessibility()


# --- Headless smoke --------------------------------------------------------

func _run_smoke() -> void:
	var state := {"status": "ok", "checks": 0}
	var thumbs := 0
	var missing := 0
	var inspect_checks := 0
	var preview_blocker_total := 0
	var preview_add_total := 0
	var base := OS.get_user_data_dir().path_join(SMOKE_DIR_NAME)
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var library_root := base.path_join("library")
	var empty_root := base.path_join("empty")
	var missing_root := base.path_join("missing")
	DirAccess.make_dir_recursive_absolute(library_root)
	DirAccess.make_dir_recursive_absolute(empty_root)

	if _core == null:
		print("BLUEPRINT_BROWSER status=failed reason=core checks=0 rows=0")
		push_error("Blueprint browser smoke failed: TownsmithCore is not available")
		get_tree().quit(1)
		return
	_expect(state, _core.create_editor_volume(5, 3, 5), "volume")

	var first_path := base.path_join("smoke_alpha.tsbp")
	var second_path := base.path_join("smoke_beta.tsbp")
	_expect(
		state,
		_save_smoke_package(
			first_path, "local:browser_smoke_alpha", "Smoke Alpha", 9, 2, 1
		),
		"save_alpha"
	)
	_expect(
		state,
		_save_smoke_package(
			second_path, "local:browser_smoke_beta", "Smoke Beta", 15, 4, 2
		),
		"save_beta"
	)

	var insert_a: Dictionary = _core.blueprint_library_insert(library_root, first_path)
	var insert_b: Dictionary = _core.blueprint_library_insert(library_root, second_path)
	_expect(state, bool(insert_a.get("ok", false)), "insert_alpha")
	_expect(state, bool(insert_b.get("ok", false)), "insert_beta")

	_root_edit.text = library_root
	_refresh()
	var snap := browser_snapshot()
	var rows: Array = snap["rows"] if snap["rows"] is Array else []
	_expect(state, bool(snap["ok"]), "load_ok")
	_expect(state, int(snap["count"]) == 2, "load_count")
	_expect(state, rows.size() == 2, "load_rows")
	_expect(state, _summary_label.text.contains(_i18n.format_int(2)), "summary_text")
	_expect(state, _is_hex16(_checksum), "summary_checksum")

	for index in range(rows.size()):
		var row: Dictionary = rows[index]
		var hash := str(row.get("hash", ""))
		_expect(state, not str(row.get("name", "")).strip_edges().is_empty(), "row_name")
		_expect(state, hash.begins_with("blake3:") and hash.length() == 71, "row_hash")
		_expect(state, int(row.get("bytes", 0)) > 0, "row_bytes")
		_expect(state, str(row.get("short_hash", "")).length() == 19, "row_short_hash")

	var names: Array = []
	for row in rows:
		names.append(str((row as Dictionary).get("name", "")))
	_expect(state, names.has("Smoke Alpha") and names.has("Smoke Beta"), "row_names")
	_expect(state, _sort_button != null and _sort_button.item_count == SORT_MODES.size(), "sort_options")
	_expect(state, _sort_button.get_item_text(1) == _t("sort_name"), "sort_label_text")
	_sort_mode = "name"
	var by_name := _visible_entries()
	_expect(state, by_name.size() == 2 and str(by_name[0]["name"]) < str(by_name[1]["name"]), "sort_name")
	_sort_mode = "size"
	var by_size := _visible_entries()
	_expect(state, by_size.size() == 2 and int(by_size[0]["bytes"]) >= int(by_size[1]["bytes"]), "sort_size")
	_sort_mode = "hash"
	_sort_button.select(0)

	if rows.size() == 2:
		var first: Dictionary = rows[0]
		var second: Dictionary = rows[1]
		_expect(state, str(first["hash"]) < str(second["hash"]), "sorted")
		_expect(state, str(snap["selected"]) == str(first["hash"]), "auto_selected")

		# One fixture thumbnail for the auto-selected package; the other stays
		# missing so both preview states are exercised.
		var selected_hash := str(first["hash"])
		var thumb_dir := base.path_join(THUMBNAIL_DIR_NAME)
		DirAccess.make_dir_recursive_absolute(thumb_dir)
		var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
		image.fill(Color(0.8, 0.35, 0.2))
		var thumb_path := thumb_dir.path_join(
			selected_hash.trim_prefix(MpPlacementUi.BLUEPRINT_HASH_PREFIX) + ".png"
		)
		_expect(state, image.save_png(thumb_path) == OK, "thumb_write")
		_refresh()
		snap = browser_snapshot()
		_expect(state, _preview_rect.texture != null, "preview_texture")
		_expect(
			state,
			_preview_state_label.text == _t("preview_loaded"),
			"preview_text"
		)
		_expect(state, _thumbnail_decodes == 2, "preview_cache")
		var icons := 0
		for index in range(_list.item_count):
			if _list.get_item_icon(index) != null:
				icons += 1
		_expect(state, icons == 1, "row_icon")
		thumbs = 1
		_select_hash(str(second["hash"]))
		_expect(state, _preview_rect.texture == null, "missing_texture")
		_expect(
			state,
			_preview_state_label.text == _t("preview_none"),
			"missing_text"
		)
		missing = 1
		_select_hash(str(first["hash"]))

		var first_details := _details_label.text
		_select_hash(str(second["hash"]))
		snap = browser_snapshot()
		_expect(state, str(snap["selected"]) == str(second["hash"]), "select_changed")
		_expect(state, _details_label.text != first_details, "details_changed")
		_expect(
			state,
			_details_label.text.contains(str(second["name"])),
			"details_name"
		)
		var selected_items := _list.get_selected_items()
		_expect(
			state,
			selected_items.size() == 1 and selected_items[0] == 1,
			"list_selection"
		)

		# Copy the selected full hash. Headless records the value without a
		# real clipboard write; Y and Ctrl+C use the same path.
		_expect(state, _copy_button != null and not _copy_button.disabled, "copy_button")
		_select_hash(str(second["hash"]))
		_handle_key_event(_smoke_key(KEY_Y))
		_expect(
			state,
			_last_copied_hash == str(second["hash"]) and _copy_requests > 0,
			"copy_key"
		)
		_last_copied_hash = ""
		_handle_key_event(_smoke_key(KEY_C, true))
		_expect(state, _last_copied_hash == str(second["hash"]), "copy_ctrl")
		_expect(state, not bool(_last_copy_result.get("written", true)), "copy_headless")
		_set_filter("no-such-package")
		copy_selected_hash()
		_expect(state, not bool(_last_copy_result.get("ok", true)), "copy_none")
		_set_filter("")
		var en_copy := _copy_button.text
		_set_locale("de")
		_expect(state, _copy_button.text != en_copy, "copy_de")
		_set_locale("en")

	# --- Filter: name, short hash, full hash, zero match, clear, selection ---
	var alpha_hash := ""
	var beta_hash := ""
	for entry in _entries:
		if str(entry.get("name", "")) == "Smoke Alpha":
			alpha_hash = str(entry.get("hash", ""))
		elif str(entry.get("name", "")) == "Smoke Beta":
			beta_hash = str(entry.get("hash", ""))
	_set_filter("alpha")
	snap = browser_snapshot()
	_expect(state, int((snap["rows"] as Array).size()) == 1, "filter_name")
	_expect(state, str(snap["selected"]) == alpha_hash, "filter_selected")
	_expect(
		state,
		_list_state_label.text == _t("empty_filter", {"text": "alpha"})
		if _visible_entries().is_empty()
		else true,
		"filter_state_hidden"
	)
	_set_filter(_short_hash(beta_hash))
	snap = browser_snapshot()
	_expect(state, int((snap["rows"] as Array).size()) == 1, "filter_short_hash")
	_expect(state, str(snap["selected"]) == beta_hash, "filter_short_selected")
	_set_filter(beta_hash)
	snap = browser_snapshot()
	_expect(state, int((snap["rows"] as Array).size()) == 1, "filter_full_hash")
	# Selecting a package, then filtering it out, moves selection to the first
	# visible row instead of keeping a hidden selection.
	_select_hash(beta_hash)
	_set_filter("alpha")
	snap = browser_snapshot()
	_expect(state, str(snap["selected"]) == alpha_hash, "filter_reselect")
	_set_filter("no-such-package")
	snap = browser_snapshot()
	_expect(state, (snap["rows"] as Array).is_empty(), "filter_zero_rows")
	_expect(state, str(snap["selected"]).is_empty(), "filter_zero_selected")
	_expect(
		state,
		_list_state_label.visible
		and _list_state_label.text == _t("empty_filter", {"text": "no-such-package"}),
		"filter_zero_text"
	)
	_set_filter("")
	snap = browser_snapshot()
	_expect(state, int((snap["rows"] as Array).size()) == 2, "filter_clear")
	_expect(state, not str(snap["selected"]).is_empty(), "filter_clear_selected")

	_i18n.set_locale("de")
	_set_filter("kein-treffer")
	_expect(
		state,
		_list_state_label.text == _t("empty_filter", {"text": "kein-treffer"}),
		"filter_de"
	)
	_set_filter("")
	_i18n.set_locale("en")

	_root_edit.text = empty_root
	_refresh()
	snap = browser_snapshot()
	_expect(state, bool(snap["ok"]), "empty_ok")
	_expect(state, int(snap["count"]) == 0, "empty_count")
	_expect(state, (snap["rows"] as Array).is_empty(), "empty_rows")
	_expect(
		state,
		_list_state_label.visible and _list_state_label.text == _t("empty"),
		"empty_state"
	)

	_root_edit.text = missing_root
	_refresh()
	snap = browser_snapshot()
	_expect(state, not bool(snap["ok"]), "error_ok")
	_expect(state, not str(snap["error"]).is_empty(), "error_code")
	_expect(
		state,
		_list_state_label.visible
		and _list_state_label.text.contains(str(snap["error"])),
		"error_state"
	)
	_expect(
		state,
		_summary_label.get_theme_color("font_color") == ERROR_COLOR,
		"error_color"
	)

	_root_edit.text = "relative/library"
	_refresh()
	snap = browser_snapshot()
	_expect(state, str(snap["error"]) == "root_not_absolute", "relative_root")

	_root_edit.text = library_root
	_refresh()
	var checksum_before := _checksum
	var summary_before: Dictionary = _core.blueprint_library_summary(library_root)
	_refresh()
	_refresh()
	snap = browser_snapshot()
	_expect(state, int(snap["count"]) == 2, "reload_count")
	_expect(state, _checksum == checksum_before, "reload_checksum")
	var summary_after: Dictionary = _core.blueprint_library_summary(library_root)
	_expect(
		state,
		str(summary_after.get("checksum", "")) == str(summary_before.get("checksum", "")),
		"library_checksum"
	)
	_expect(
		state,
		int(summary_after.get("count", -1)) == int(summary_before.get("count", -1)),
		"library_count"
	)

	var controls: Array = [_root_edit, _filter_edit, _refresh_button, _list, _back_button]
	for index in range(controls.size()):
		var control: Control = controls[index]
		var description := control.accessibility_description.strip_edges()
		_expect(
			state,
			not control.accessibility_name.strip_edges().is_empty(),
			"a11y_name"
		)
		_expect(state, not description.is_empty(), "a11y_description")
		_expect(
			state,
			description.length() <= MAX_A11Y_DESCRIPTION,
			"a11y_bound"
		)

	var en_keys: Array = STRINGS["en"].keys()
	var de_keys: Array = STRINGS["de"].keys()
	var parity := en_keys.size() == de_keys.size()
	for key in en_keys:
		if not STRINGS["de"].has(key):
			parity = false
		if str(STRINGS["en"][key]).strip_edges().is_empty():
			parity = false
		if str(STRINGS["de"].get(key, "")).strip_edges().is_empty():
			parity = false
	_expect(state, parity, "locale_keys")
	_set_locale("de")
	snap = browser_snapshot()
	_expect(state, (snap["rows"] as Array).size() == 2, "locale_rows")
	_expect(state, _title_label.text == str(STRINGS["de"]["title"]), "locale_title")
	_set_locale("en")
	_expect(state, _title_label.text == str(STRINGS["en"]["title"]), "locale_restore")

	AppState.blueprint_browser_return = false
	_expect(state, back_target().is_empty(), "back_standalone")
	AppState.blueprint_browser_return = true
	_expect(state, back_target() == "res://main_menu.tscn", "back_menu")
	AppState.blueprint_browser_return = false
	_expect(state, back_target().is_empty(), "back_reset")

	# Keyboard: list wrap/edges, Tab focus transfer, Esc clears then leaves,
	# Enter stays read-only, and the current-row/hint labels are populated.
	_set_filter("")
	_apply_initial_focus()
	_expect(state, str(browser_snapshot()["focus"]) == FOCUS_LIST, "keys_focus_list")
	var visible: Array = _visible_entries()
	_expect(state, visible.size() == 2, "keys_rows")
	_select_hash(str((visible[0] as Dictionary).get("hash", "")))
	_handle_key_event(_smoke_key(KEY_DOWN))
	_expect(state, _selected_visible_index() == 1, "keys_down")
	_handle_key_event(_smoke_key(KEY_UP))
	_expect(state, _selected_visible_index() == 0, "keys_up")
	_handle_key_event(_smoke_key(KEY_END))
	_expect(state, _selected_visible_index() == 1, "keys_end")
	_handle_key_event(_smoke_key(KEY_DOWN))
	_expect(state, _selected_visible_index() == 0, "keys_wrap_down")
	_handle_key_event(_smoke_key(KEY_UP))
	_expect(state, _selected_visible_index() == 1, "keys_wrap_up")
	_handle_key_event(_smoke_key(KEY_HOME))
	_expect(state, _selected_visible_index() == 0, "keys_home")
	_handle_key_event(_smoke_key(KEY_TAB))
	_expect(state, str(browser_snapshot()["focus"]) == FOCUS_FILTER, "keys_focus_filter")
	_set_filter("alpha")
	_expect(state, (browser_snapshot()["rows"] as Array).size() == 1, "keys_filter")
	var leaves_before := int(browser_snapshot()["leaves"])
	_handle_key_event(_smoke_key(KEY_ESCAPE))
	_expect(state, _filter_text.is_empty(), "keys_esc_clear")
	_expect(state, str(browser_snapshot()["focus"]) == FOCUS_FILTER, "keys_esc_stays")
	_handle_key_event(_smoke_key(KEY_ESCAPE))
	_expect(state, int(browser_snapshot()["leaves"]) == leaves_before + 1, "keys_esc_leave")
	_focus_list()
	_set_filter("")
	_handle_key_event(_smoke_key(KEY_ENTER))
	_expect(state, str(browser_snapshot()["current"]).strip_edges() != "", "keys_current")
	_expect(state, _message_label.text == _t("message_readonly"), "keys_readonly")
	_expect(state, not _keys_hint_label.text.strip_edges().is_empty(), "keys_hint")
	_set_locale("de")
	var de_hint := _keys_hint_label.text
	_set_locale("en")
	_expect(state, not de_hint.is_empty() and de_hint != _keys_hint_label.text, "keys_hint_de")

	# --- Declared dependencies: a package the library cannot activate is still
	# listed, its declaration is explicit, and a plain package stays resolved.
	var deps_path := base.path_join("smoke_deps.tsbp")
	var save_deps: Dictionary = _core.editor_save_blueprint_with_dependencies(
		deps_path,
		"local:browser_smoke_deps",
		"Smoke Deps",
		PackedStringArray(["local:browser_smoke_alpha", "mymod", "zzz_missing"]),
		PackedStringArray()
	)
	_expect(state, bool(save_deps.get("ok", false)), "save_deps")
	var insert_deps: Dictionary = _core.blueprint_library_insert_with_dependencies(
		library_root,
		deps_path,
		PackedStringArray(["local:browser_smoke_alpha", "mymod", "zzz_missing"])
	)
	_expect(state, bool(insert_deps.get("ok", false)), "insert_deps")

	_set_filter("")
	_refresh()
	snap = browser_snapshot()
	_expect(state, int(snap["count"]) == 3, "deps_count")
	_expect(state, (snap["rows"] as Array).size() == 3, "deps_rows")

	var deps_hash := ""
	var deps_declared := -1
	var deps_resolved := true
	var plain_resolved := true
	var plain_empty := true
	for entry in _entries:
		var is_deps := str(entry.get("id", "")) == "local:browser_smoke_deps"
		if is_deps:
			deps_hash = str(entry.get("hash", ""))
			deps_declared = (entry.get("dependencies", []) as Array).size()
			deps_resolved = bool(entry.get("resolved", true))
		else:
			if not bool(entry.get("resolved", false)):
				plain_resolved = false
			if not (entry.get("dependencies", []) as Array).is_empty():
				plain_empty = false
	_expect(state, not deps_hash.is_empty(), "deps_listed")
	_expect(state, deps_declared == 3, "deps_declared")
	_expect(state, not deps_resolved, "deps_unresolved")
	_expect(state, plain_resolved, "deps_plain_resolved")
	_expect(state, plain_empty, "deps_plain_empty")
	_expect(
		state,
		_row_text(_find_entry(deps_hash)).contains(_t("row_deps_suffix")),
		"deps_row_suffix"
	)
	_select_hash(deps_hash)
	var deps_entry := _find_entry(deps_hash)
	var present_line := _t(
		"details_dep_present", {"id": "local:browser_smoke_alpha"}
	)
	var missing_line := _t("details_dep_missing", {"id": "mymod"})
	_expect(state, _details_label.text.contains("mymod"), "deps_details")
	_expect(
		state,
		_details_label.text.contains(present_line),
		"deps_present_marker"
	)
	inspect_checks += 1
	_expect(
		state,
		_details_label.text.contains(missing_line),
		"deps_missing_marker"
	)
	inspect_checks += 1
	var present_index := _details_label.text.find(present_line)
	var missing_index := _details_label.text.find(missing_line)
	_expect(
		state,
		present_index >= 0 and missing_index > present_index,
		"deps_inspect_order"
	)
	inspect_checks += 1
	var inspect_present := 0
	var inspect_missing := 0
	for raw in deps_entry.get("dependencies", []):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		if bool((raw as Dictionary).get("present", false)):
			inspect_present += 1
		else:
			inspect_missing += 1
	_expect(state, inspect_present == 1, "deps_inspect_present")
	inspect_checks += 1
	_expect(state, inspect_missing == 2, "deps_inspect_missing")
	inspect_checks += 1
	_expect(
		state,
		not bool(deps_entry.get("dependencies_resolved", true)),
		"deps_inspect_unresolved"
	)
	inspect_checks += 1
	_expect(
		state,
		(deps_entry.get("missing_dependencies", []) as Array) == ["mymod", "zzz_missing"],
		"deps_inspect_missing_list"
	)
	inspect_checks += 1
	_select_hash(alpha_hash)
	_expect(
		state,
		_details_label.text.contains(_t("details_deps_none")),
		"deps_details_none"
	)
	_set_locale("de")
	_select_hash(deps_hash)
	_expect(
		state,
		_details_label.text.contains(
			_t("details_dep_missing", {"id": "mymod"})
		),
		"deps_details_de"
	)
	_set_locale("en")
	_select_hash(alpha_hash)

	# --- Activation preview: every entry carries a read-only blocker list and
	# the definitions it would add; the details pane renders both. ---
	var ready_entries := 0
	var blocked_entries := 0
	var preview_order_ok := true
	var blocker_rank := {
		"deps.missing": 0,
		"id.duplicate": 1,
		"kind.conflict": 2,
		"content.mismatch": 3,
		"package.corrupt": 4,
	}
	for entry in _entries:
		var blockers: Array = entry.get("preview_blockers", [])
		var adds: Array = entry.get("preview_adds", [])
		preview_blocker_total += blockers.size()
		preview_add_total += adds.size()
		if bool(entry.get("preview_would_load", false)):
			ready_entries += 1
			if not blockers.is_empty():
				preview_order_ok = false
		else:
			blocked_entries += 1
			if blockers.is_empty():
				preview_order_ok = false
		if adds.size() != 1:
			preview_order_ok = false
		elif typeof(adds[0]) != TYPE_DICTIONARY:
			preview_order_ok = false
		else:
			var add: Dictionary = adds[0]
			if str(add.get("kind", "")) != "blueprint":
				preview_order_ok = false
			if str(add.get("id", "")) != str(entry.get("id", "")):
				preview_order_ok = false
		var previous_rank := -1
		var previous_id := ""
		for raw in blockers:
			if typeof(raw) != TYPE_DICTIONARY:
				preview_order_ok = false
				continue
			var blocker: Dictionary = raw
			var code := str(blocker.get("code", ""))
			var blocker_id := str(blocker.get("id", ""))
			var rank := int(blocker_rank.get(code, 99))
			if rank < previous_rank:
				preview_order_ok = false
			if rank == previous_rank and blocker_id < previous_id:
				preview_order_ok = false
			previous_rank = rank
			previous_id = blocker_id
	_expect(state, ready_entries == 2, "preview_ready_entries")
	_expect(state, blocked_entries == 1, "preview_blocked_entries")
	_expect(state, preview_blocker_total == 2, "preview_blocker_count")
	_expect(state, preview_add_total == 3, "preview_add_count")
	_expect(state, preview_order_ok, "preview_order")

	_select_hash(deps_hash)
	_expect(state, _details_label.text.contains(_t("preview_heading")), "preview_heading")
	_expect(
		state,
		_details_label.text.contains(
			_t("preview_block_deps_missing", {"id": "mymod"})
		),
		"preview_missing_mymod"
	)
	_expect(
		state,
		_details_label.text.contains(
			_t("preview_block_deps_missing", {"id": "zzz_missing"})
		),
		"preview_missing_zzz"
	)
	var preview_mymod := _details_label.text.find(
		_t("preview_block_deps_missing", {"id": "mymod"})
	)
	var preview_zzz := _details_label.text.find(
		_t("preview_block_deps_missing", {"id": "zzz_missing"})
	)
	_expect(
		state,
		preview_mymod >= 0 and preview_zzz > preview_mymod,
		"preview_order_text"
	)
	_select_hash(alpha_hash)
	_expect(state, _details_label.text.contains(_t("preview_ready")), "preview_ready_text")
	_expect(
		state,
		_details_label.text.contains(
			_t("preview_add_line", {
				"kind": "blueprint",
				"id": "local:browser_smoke_alpha",
			})
		),
		"preview_add_line"
	)
	_set_locale("de")
	_select_hash(deps_hash)
	_expect(
		state,
		_details_label.text.contains(
			_t("preview_block_deps_missing", {"id": "mymod"})
		),
		"preview_de"
	)
	_set_locale("en")
	_select_hash(alpha_hash)
	_sort_mode = "hash"
	_sort_button.select(0)

	# --- Gallery: the same visible entries as thumbnail cards, with the list's
	# selection and details shared in both directions. ---
	_set_filter("")
	_sort_mode = "hash"
	_sort_button.select(0)
	_focus_list()
	_refresh()
	var decodes_before := _thumbnail_decodes
	var gallery_before := _selected_hash
	_handle_key_event(_smoke_key(KEY_G))
	_expect(state, _view_mode == VIEW_GALLERY, "gallery_mode")
	_expect(state, _gallery_cards.size() == 3, "gallery_cards")
	_expect(state, not _list.visible and _gallery_scroll.visible, "gallery_visible")
	_expect(state, _thumbnail_decodes == decodes_before, "gallery_cache")
	_expect(state, _selected_hash == gallery_before, "gallery_selection")
	var cards_with_preview := 0
	var cards_deps := 0
	var target_card: Button = null
	for key in _gallery_cards:
		var card: Button = _gallery_cards[key]
		if card.has_node("Body/Thumbnail"):
			cards_with_preview += 1
		if card.has_node("Body/Deps"):
			cards_deps += 1
		if str(card.get_meta("hash", "")) == deps_hash:
			target_card = card
	_expect(state, cards_with_preview == 1, "gallery_thumb")
	_expect(state, cards_deps == 1, "gallery_deps_badge")
	_expect(state, target_card != null, "gallery_deps_card")
	if target_card != null:
		_on_card_pressed(deps_hash)
		_expect(state, _selected_hash == deps_hash, "gallery_card_select")
		_expect(state, _details_label.text.contains("mymod"), "gallery_card_details")
	_handle_key_event(_smoke_key(KEY_G))
	_expect(state, _view_mode == VIEW_LIST, "gallery_back_mode")
	_expect(state, not _gallery_scroll.visible and _list.visible, "gallery_back_visible")
	_expect(state, _list.item_count == 3, "gallery_back_rows")
	_expect(state, _selected_hash == deps_hash, "gallery_back_selection")
	_select_hash(alpha_hash)

	# --- Dependencies sort: resolved packages group first, unresolved last, and
	# the existing hash tiebreak still orders each group. The selection, its
	# details, the gallery order, and the previous Hash order all survive the
	# switch. ---
	_expect(state, _sort_button.get_item_text(4) == _t("sort_deps"), "depsort_label")
	_expect(
		state,
		not str(STRINGS["de"]["sort_deps"]).is_empty()
		and str(STRINGS["de"]["sort_deps"]) != str(STRINGS["en"]["sort_deps"]),
		"depsort_label_de"
	)
	var hash_order := _visible_entries()
	var hash_first := str((hash_order[0] as Dictionary).get("hash", ""))
	_select_hash(deps_hash)
	_on_sort_selected(4)
	_expect(state, _sort_mode == "deps", "depsort_mode")
	var deps_order := _visible_entries()
	_expect(state, deps_order.size() == 3, "depsort_rows")
	var groups_ok := true
	var tiebreak_ok := true
	for index in range(1, deps_order.size()):
		var entry: Dictionary = deps_order[index]
		var prev: Dictionary = deps_order[index - 1]
		var entry_resolved := bool(entry.get("resolved", true))
		var prev_resolved := bool(prev.get("resolved", true))
		if not prev_resolved and entry_resolved:
			groups_ok = false
		if entry_resolved == prev_resolved:
			if str(entry.get("hash", "")) < str(prev.get("hash", "")):
				tiebreak_ok = false
	_expect(state, groups_ok, "depsort_groups")
	_expect(state, tiebreak_ok, "depsort_hash_tiebreak")
	_expect(
		state,
		bool((deps_order[0] as Dictionary).get("resolved", true)),
		"depsort_resolved_first"
	)
	_expect(
		state,
		not bool((deps_order[deps_order.size() - 1] as Dictionary).get("resolved", true)),
		"depsort_unresolved_last"
	)
	_expect(state, _selected_hash == deps_hash, "depsort_selection")
	_expect(state, _selected_visible_index() == 2, "depsort_selection_index")
	_expect(state, _details_label.text.contains("mymod"), "depsort_details")
	_expect(
		state,
		_details_label.text.contains(_t("details_dep_missing", {"id": "mymod"})),
		"depsort_details_missing"
	)
	_focus_list()
	_handle_key_event(_smoke_key(KEY_G))
	_expect(state, _view_mode == VIEW_GALLERY, "depsort_gallery_mode")
	var card_order_ok := _gallery.get_child_count() == _list.item_count
	if card_order_ok:
		var card_index := 0
		for child in _gallery.get_children():
			if str(child.get_meta("hash", "")) != str(
				_list.get_item_metadata(card_index)
			):
				card_order_ok = false
				break
			card_index += 1
	_expect(state, card_order_ok, "depsort_gallery_order")
	_handle_key_event(_smoke_key(KEY_G))
	_expect(state, _view_mode == VIEW_LIST, "depsort_gallery_back")
	_on_sort_selected(0)
	_expect(state, _sort_mode == "hash", "depsort_back_mode")
	var restored := _visible_entries()
	var restored_ok := restored.size() == hash_order.size()
	if restored_ok:
		for index in range(restored.size()):
			if str(restored[index].get("hash", "")) != str(
				hash_order[index].get("hash", "")
			):
				restored_ok = false
				break
	_expect(state, restored_ok, "depsort_hash_restore")
	_expect(
		state,
		str((_visible_entries()[0] as Dictionary).get("hash", "")) == hash_first,
		"depsort_hash_first"
	)
	_expect(state, _selected_hash == deps_hash, "depsort_back_selection")

	var status := str(state["status"])
	var checks := int(state["checks"])
	var output_rows := _entries.size()
	_remove_tree(base)
	if status == "ok":
		print("BLUEPRINT_BROWSER status=ok checks=%d rows=%d thumbs=%d missing=%d filter=1 keys=1 sort=1 copy=1 deps=1 gallery=1 depsort=1" % [
			checks, output_rows, thumbs, missing
		])
		print("BLUEPRINT_DEPS_INSPECT status=ok present=1 missing=1 order=1 checks=%d" % inspect_checks)
		print(
			"BLUEPRINT_ACTIVATION_PREVIEW status=ok blockers=%d adds=%d ready=1 blocked=1 order=1"
			% [preview_blocker_total, preview_add_total]
		)
		get_tree().quit(0)
		return
	print(
		"BLUEPRINT_BROWSER status=failed reason=%s checks=%d rows=%d thumbs=%d missing=%d filter=1 keys=1 sort=1"
		% [status, checks, output_rows, thumbs, missing]
	)
	push_error("Blueprint browser smoke failed: " + status)
	get_tree().quit(1)


## Focused dependency-activation contract (`--dependency-smoke`).
##
## Builds a deterministic library with a resolvable chain, a missing id, a
## cycle, and a duplicate id, then drives the browser action through its real
## keyboard/pad seams. Activation is session-only, so every step also asserts
## the library checksum is unchanged.
func _run_dependency_smoke() -> void:
	var state := {"status": "ok", "checks": 0}
	var base := OS.get_user_data_dir().path_join(SMOKE_DIR_NAME + "_deps")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var library_root := base.path_join("library")
	DirAccess.make_dir_recursive_absolute(library_root)

	if _core == null:
		print("BLUEPRINT_DEPS status=failed reason=core checks=0")
		push_error("Blueprint dependency smoke failed: TownsmithCore is not available")
		get_tree().quit(1)
		return
	_expect(state, _core.create_editor_volume(6, 3, 6), "volume")

	# id -> declared mods. The two `browser_dep_dup` entries share an id but
	# have different volumes, so the resolver must refuse instead of picking.
	var fixtures: Array = [
		{"file": "alpha", "id": "local:browser_dep_alpha", "size": 3, "mods": []},
		{"file": "base", "id": "local:browser_dep_base", "size": 4, "mods": ["local:browser_dep_alpha"]},
		{"file": "mid", "id": "local:browser_dep_mid", "size": 5, "mods": ["local:browser_dep_base"]},
		{"file": "top", "id": "local:browser_dep_top", "size": 6, "mods": ["local:browser_dep_mid"]},
		{"file": "missing", "id": "local:browser_dep_missing", "size": 3, "mods": ["zzz_missing"]},
		{"file": "cycle_a", "id": "local:browser_dep_cycle_a", "size": 3, "mods": ["local:browser_dep_cycle_b"]},
		{"file": "cycle_b", "id": "local:browser_dep_cycle_b", "size": 3, "mods": ["local:browser_dep_cycle_a"]},
		{"file": "dup_one", "id": "local:browser_dep_dup", "size": 3, "mods": []},
		{"file": "dup_two", "id": "local:browser_dep_dup", "size": 5, "mods": []},
		{"file": "dup_user", "id": "local:browser_dep_dup_user", "size": 3, "mods": ["local:browser_dep_dup"]},
	]
	for raw in fixtures:
		var fixture: Dictionary = raw
		var file: String = str(fixture["file"])
		var path := base.path_join(file + ".tsbp")
		_expect(
			state,
			_save_dependency_package(
				path,
				str(fixture["id"]),
				"Dependency " + file,
				int(fixture["size"]),
				fixture["mods"]
			),
			"save_" + file
		)
		var active := PackedStringArray(["base"])
		for mod_id in fixture["mods"]:
			active.append(str(mod_id))
		var insert: Dictionary = _core.blueprint_library_insert_with_dependencies(
			library_root, path, active
		)
		_expect(state, bool(insert.get("ok", false)), "insert_" + file)

	_root_edit.text = library_root
	_refresh()
	var snap := browser_snapshot()
	_expect(state, bool(snap["ok"]), "library_ok")
	_expect(state, int(snap["count"]) == fixtures.size(), "library_count")
	var library_checksum := _checksum
	var top_hash := _hash_for_id("local:browser_dep_top")
	_expect(state, not top_hash.is_empty(), "top_listed")
	_select_hash(top_hash)
	_expect(
		state,
		_activation_button != null
		and _activation_button.visible
		and not _activation_button.disabled,
		"activate_action"
	)

	# --- Resolvable chain, Reduced motion: no Tween, names and order ------
	var motion_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	_activation_button.grab_focus()
	_expect(state, _activation_button.has_focus(), "activate_focus")
	_expect(state, _handle_key_event(_smoke_key(KEY_ENTER)), "activate_key")
	_expect(state, activation_confirmation_open(), "confirm_open")
	_expect(state, activation_instant(), "confirm_instant")
	_expect(state, not UiMotion.is_active(_activation_confirm), "confirm_no_tween")
	var confirm_text := activation_confirmation_text()
	_expect(state, confirm_text.contains("local:browser_dep_alpha"), "confirm_alpha")
	_expect(state, confirm_text.contains("local:browser_dep_base"), "confirm_base")
	_expect(state, confirm_text.contains("local:browser_dep_mid"), "confirm_mid")
	var pending_ids: Array = []
	for raw in activation_pending().get("order", []):
		pending_ids.append(str((raw as Dictionary).get("id", "")))
	_expect(
		state,
		pending_ids == [
			"local:browser_dep_alpha",
			"local:browser_dep_base",
			"local:browser_dep_mid",
		],
		"confirm_order"
	)
	MenuSettings.apply_reduced_motion(motion_before)

	# --- Cancel writes nothing -------------------------------------------
	var active_before: Dictionary = active_content()
	_expect(state, (active_before["mods"] as Array).is_empty(), "cancel_empty")
	var cancelled: Dictionary = cancel_dependency_activation()
	_expect(state, str(cancelled.get("status", "")) == "cancelled", "cancel_status")
	_expect(state, not activation_confirmation_open(), "cancel_closed")
	_expect(state, active_content() == active_before, "cancel_no_write")

	# --- Pad opens the confirmation, keyboard confirms it -----------------
	_activation_button.grab_focus()
	_expect(state, handle_pad("ui_accept"), "pad_request")
	_expect(state, activation_confirmation_open(), "pad_confirm_open")
	_expect(state, _activation_ok_button.has_focus(), "confirm_ok_focus")
	_expect(state, _handle_key_event(_smoke_key(KEY_ENTER)), "confirm_key")
	_expect(state, int(activation_commits()) == 1, "confirm_commits")
	var active_after: Dictionary = active_content()
	_expect(state, (active_after["mods"] as Array).size() == 3, "confirm_active")
	for expected_id in [
		"local:browser_dep_alpha", "local:browser_dep_base", "local:browser_dep_mid"
	]:
		_expect(state, (active_after["mods"] as Array).has(expected_id), "confirm_" + expected_id)
	_expect(state, _checksum == library_checksum, "confirm_readonly")

	# --- Idempotent: a repeat reports satisfied and adds nothing ----------
	_activation_button.grab_focus()
	_expect(state, _handle_key_event(_smoke_key(KEY_ENTER)), "repeat_key")
	var repeat := last_activation_result()
	_expect(state, str(repeat.get("status", "")) == "satisfied", "repeat_status")
	_expect(state, (repeat.get("order", []) as Array).is_empty(), "repeat_order")
	_expect(state, not activation_confirmation_open(), "repeat_no_dialog")
	_expect(state, active_content() == active_after, "repeat_set")
	_expect(state, int(activation_commits()) == 1, "repeat_commits")

	# --- Missing, cycle, duplicate fail closed with no writes -------------
	var failures: Array = [
		{"id": "local:browser_dep_missing", "code": "deps.missing", "flag": "missing"},
		{"id": "local:browser_dep_cycle_a", "code": "deps.cycle", "flag": "cycle"},
		{"id": "local:browser_dep_dup_user", "code": "deps.duplicate", "flag": "duplicate"},
	]
	for raw in failures:
		var failure: Dictionary = raw
		var flag: String = str(failure["flag"])
		_select_hash(_hash_for_id(str(failure["id"])))
		_activation_button.grab_focus()
		_expect(state, _handle_key_event(_smoke_key(KEY_ENTER)), flag + "_key")
		var result := last_activation_result()
		_expect(state, str(result.get("status", "")) == "blocked", flag + "_blocked")
		var blockers: Array = result.get("blockers", [])
		_expect(
			state,
			blockers.size() > 0
			and str((blockers[0] as Dictionary).get("code", "")) == str(failure["code"]),
			flag + "_code"
		)
		_expect(state, not activation_confirmation_open(), flag + "_no_dialog")
		_expect(state, active_content() == active_after, flag + "_no_write")

	# --- Bounded a11y names/descriptions, including pseudo expansion ------
	for control in [
		_activation_button, _activation_confirm, _activation_ok_button, _activation_cancel_button
	]:
		var label: Control = control
		_expect(state, not label.accessibility_name.strip_edges().is_empty(), "a11y_name")
		_expect(state, label.accessibility_name.length() <= MAX_A11Y_NAME, "a11y_name_bound")
		_expect(state, not label.accessibility_description.strip_edges().is_empty(), "a11y_desc")
		_expect(
			state,
			label.accessibility_description.length() <= MAX_A11Y_NAME,
			"a11y_desc_bound"
		)
	var pseudo := "«" + str(STRINGS["de"]["a11y_activate_desc"]) + "»"
	_expect(state, _bounded_action(pseudo).length() <= MAX_A11Y_NAME, "a11y_pseudo_bound")

	# --- EN/DE parity for every string, including the new keys ------------
	var parity := true
	for key in STRINGS["en"]:
		if not STRINGS["de"].has(key):
			parity = false
		elif str(STRINGS["en"][key]).strip_edges().is_empty():
			parity = false
		elif str(STRINGS["de"][key]).strip_edges().is_empty():
			parity = false
	_expect(state, parity, "i18n_parity")
	_expect(
		state,
		str(STRINGS["en"]["activate_deps"]) != str(STRINGS["de"]["activate_deps"]),
		"i18n_de"
	)

	var status := str(state["status"])
	var checks := int(state["checks"])
	_remove_tree(base)
	if status == "ok":
		print(
			"BLUEPRINT_DEPS status=ok checks=%d resolved=1 order=1 missing=1 cycle=1 idempotent=1 duplicate=1 cancel=1 pad=1 a11y=1 i18n=1 readonly=1"
			% checks
		)
		get_tree().quit(0)
		return
	print("BLUEPRINT_DEPS status=failed reason=%s checks=%d" % [status, checks])
	push_error("Blueprint dependency smoke failed: " + status)
	get_tree().quit(1)


## Save one deterministic package with declared mod dependencies.
func _save_dependency_package(
	path: String, id: String, name: String, size: int, mods: Array
) -> bool:
	if not _core.editor_clear():
		return false
	if not _core.editor_fill_box(0, 0, 0, size, 2, size, 1):
		return false
	var mod_ids := PackedStringArray()
	for mod_id in mods:
		mod_ids.append(str(mod_id))
	var saved: Dictionary = _core.editor_save_blueprint_with_dependencies(
		path, id, name, mod_ids, PackedStringArray()
	)
	return bool(saved.get("ok", false))


## Hash of the first catalog entry with `id`, or empty.
func _hash_for_id(id: String) -> String:
	for entry in _entries:
		if str(entry.get("id", "")) == id:
			return str(entry.get("hash", ""))
	return ""


func _expect(state: Dictionary, condition: bool, code: String) -> void:
	state["checks"] = int(state["checks"]) + 1
	if str(state["status"]) == "ok" and not condition:
		state["status"] = code


func _save_smoke_package(
	path: String,
	id: String,
	name: String,
	size: int,
	height: int,
	material: int
) -> bool:
	if not _core.editor_clear():
		return false
	if not _core.editor_fill_box(0, 0, 0, size, height, size, material):
		return false
	var saved: Dictionary = _core.editor_save_blueprint(path, id, name)
	return bool(saved.get("ok", false))


func _is_hex16(value: String) -> bool:
	if value.length() != 16:
		return false
	for index in range(value.length()):
		var character := value[index]
		if not (
			(character >= "0" and character <= "9")
			or (character >= "a" and character <= "f")
		):
			return false
	return true


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		if name != "." and name != "..":
			var child := path.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _smoke_key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event
