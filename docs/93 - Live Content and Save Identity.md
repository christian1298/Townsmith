---
title: Live Content and Save Identity
project: Townsmith
status: accepted
updated: 2026-12-26
tags:
  - townsmith
  - modding
  - content
  - server
  - save
---

# 93 — Live Content and Save Identity

> [!abstract] What this note is
> The implementation contract behind **D-045 (Accepted 2026-12-04)**: how one content pack becomes live in a server world and how that identity travels with the save. The contract is fixed; the implementation slices are tracked in [[91 - Phase 7 Modding Plan]]. The base-only server remains the default unless the opt-in `--content-packs`/`--live-pack` flags are supplied; this note does not replace [[06 - Modding and Resource Packs]], [[87 - Save Schema Freeze]], or [[91 - Phase 7 Modding Plan]].

### CI gate (2026-12-04)

The `Content validation` CI job resolves the merged pack set (`townsmith-content resolve content/mods`, requiring `CONTENT_RESOLVE status=ok packs=2`) and resolves the opt-in live pack (`townsmith-server --check-content-packs content/mods --live-pack copper:age`, requiring `SERVER_CONTENT_LIVE pack=copper:age`). The two checksums differ by design: `resolve` covers both packs (19 definitions), while `--live-pack` covers only the selected pack (11 definitions).

### Implementation status (2026-12-04)

Merged: `RuntimeContent` base+live resolution with `runtime.base_override` / `runtime.duplicate_definition` / `runtime.invalid_documents` and a canonical `blake3` `documents_checksum` (#671); outer save v3 `content` identity with `save.invalid_content_identity`, `save.content_identity_missing`, `save.content_missing`, `save.content_mismatch` (#672); `--content-packs DIR --live-pack ID` startup resolution printing `SERVER_CONTENT_LIVE` and refusing to open a mismatched save (#673); `townsmith-content resolve` for the merged runtime checksum (#674); CI gates for both resolve paths (#675). The live pack is consumed for content-definition reads, dependency resolution, and placement pricing on both server and bridge (server updates landed earlier; bridge live pricing in Wave 104). The placed-live-building save/load roundtrip, mod-manager live-pack selection/world activation, and bounded definition listing landed in Wave 105 (below). Still open: footprints, production, prop/room/building costs, simulation lookups from `RuntimeContent`, broader bridge v3 header mirroring, Q-130 adoption/switching/rebinding (D-056 proposed), multi-pack live selection, and migration fixtures (D-036/D-037 proposed).

## 1. Current state

Base-only worlds still run the built-in registry. Opt-in `--content-packs <dir> --live-pack <id>` resolves one live pack through `RuntimeContent`, writes outer-v3 `content` identity, fails closed on missing/mismatched saves, and serves content-definition reads, dependency resolution, and placement pricing on both server and bridge. The core and surface pieces merged:

- typed documents and reference validation (`content_docs.rs`),
- deterministic discovery/order (`content_loader.rs`),
- fail-closed document merge (`content_merge.rs`),
- `townsmith-content validate` and `townsmith-content definitions` (#1361),
- `townsmith-content save inspect --content-dir` and `save diff`,
- a bridge pack list (`content_packs_json`), live catalog (`content_live_packs_json`, #1355), structured and batch definition reads (`content_definition_json`, `content_definitions_json`, #1362/#1363),
- the authoritative server read-only `content_definition` command and debug MP client query path (#1362),
- a mod manager with local pack selection and a profile-local single live-pack selection/world activation (#1364), plus resource-pack overrides (including tile roughness/emissive, #1356).

What is missing is live consumption of the remaining definition fields (footprints, production, non-placement costs, simulation) and the Q-130 adoption/switching/migration path; multi-pack live merge remains out of scope.

## 2. Why the save must carry the identity

A world built with a pack contains IDs and placement semantics that the base registry does not define. Loading it without the pack would either drop buildings or reinterpret IDs. The save therefore records the pack identity, and load fails closed instead of guessing. This is the same reasoning as D-034 for the bridge content envelope, but the server cannot reuse outer v2: that version is reserved for the bridge.

## 3. Save shape (outer v3)

```json
{
  "format_version": 3,
  "content": {
    "pack_id": "copper:age",
    "pack_version": "0.1.0",
    "documents_checksum": "blake3:<64 hex>"
  },
  "tick": 1234,
  "...": "unchanged v1 world fields"
}
```

Rules:

1. Base-only servers keep writing outer **v1** and remain byte-identical. Outer **v2** stays the bridge envelope and is rejected by the server.
2. A live-pack server writes **v3** only. The `content` object is required in v3.
3. `documents_checksum` is BLAKE3 over the merged, canonically ordered document set: `materials`, `props`, `rooms`, `recipes`, `buildings`, `tech`. It is not the world checksum and does not enter it.
4. Unknown outer versions still fail with `save.unsupported_version`.

## 4. Load matrix

| Save | Server | Result |
|---|---|---|
| v1 base-only | base-only | load, byte-identical save |
| v1 base-only | live pack | `save.content_identity_missing` |
| v3 pack | same pack id/version/checksum | load |
| v3 pack | pack id/version/checksum differs | `save.content_mismatch` |
| v3 pack | base-only | `save.unsupported_version` |
| v2 | any server | `save.unsupported_version` |
| future | any server | `save.unsupported_version`, no `.bak` downgrade |

A mismatch never falls back to base and never rotates the backup.

## 5. Runtime resolution

- Lookup order: live pack first, base second. An ID in neither fails with the existing `content.*`/`docs.*` code.
- Building, recipe, and tech validation runs at startup on the merged documents; a reference failure prevents listen rather than failing per command.
- Placement, consumption, and production use the resolved building/recipe records; the world checksum algorithm is unchanged.
- Resource packs remain presentation-only and are not part of the server save identity.

## 6. Operator surface

```bash
# Check only (today's behavior)
townsmith-server --content-packs content/mods

# Proposed live mode
townsmith-server --content-packs content/mods --live-pack copper:age \
  --listen 47015 --save /srv/townsmith/world.json
```

Startup prints `SERVER_CONTENT_LIVE pack=<id> version=<v> checksum=<hex> status=ok`. A mismatch at load prints the code and exits without saving.

The bridge mirrors the same opt-in; without it the bridge registry stays base-only.

## 7. Test plan

1. Byte-identical v1 round trip on a base-only server.
2. v3 round trip with one pack; reopen with the same pack.
3. Every row of the load matrix, including no `.tmp`/`.bak` residue.
4. Startup rejection for unknown document references.
5. Placement of a pack building, save/load, and checksum equality.
6. Bridge opt-in shows the same pack order and IDs.
7. Cross-platform canonical document checksum golden.

## 8. Open questions

- **Q-130:** how does an existing world adopt, switch, or drop a live pack without silently reinterpreting IDs?
- Should a live-pack server refuse to *start* without `--save` (to avoid an unsaved world)? Not decided.
- Should the bridge refuse pack content when the server is base-only, or warn? Not decided.

## 9. Non-goals

Multi-pack live merge, in-place pack switching, Workshop download, script sandboxing, and client-authoritative content are out of scope for this contract.

## Proposed next step (Q-130)

D-056 (proposed) answers Q-130 without changing this contract's load matrix. Adoption, switching, and dropping happen offline through `townsmith-content save rebind`: preview first, a new output file (the input is untouched), the target identity resolved through the same `RuntimeContent` path, and an explicit accept before any saved pack ID can be dropped. The server never rebinds a loaded world; a switch is stop, rebind, restart with the target pack. The read-only D-035 mode stays an inspection surface, not a migration surface. See [[10 - Decisions]] D-056.

## Startup slice (2026-12-04)

The server now resolves one live pack before it loads a save or binds a socket:

```bash
townsmith-server --listen 47015 --save world.json \
  --content-packs content/mods --live-pack copper:age
```

- `--content-packs DIR` keeps the existing read-only manifest/order/document check, including cross-document reference validation, and prints `SERVER_CONTENT_PACKS ... status=ok`.
- `--live-pack ID` additionally resolves exactly that pack, validates its documents and references through `RuntimeContent`, and prints
  `SERVER_CONTENT_LIVE pack=copper:age version=0.1.0 definitions=11 checksum=blake3:... status=ok`.
- `--live-pack` without `--content-packs` fails with `content.packs_required`; an unknown id fails with `content.live_pack_missing`; a malformed pack fails with its `content.*`/`docs.*`/`runtime.*` code before any socket.
- `--check-content-packs DIR --live-pack ID` prints both markers and exits 0 without binding.
- A new world records the live identity in its save (`format_version: 3`, `content { pack_id, pack_version, documents_checksum }`). On load the server compares the saved identity with the configured one and exits 1 with `save.content_mismatch`, `save.content_identity_missing` (live server, base save), or `save.content_missing` (base server, live save).
- This slice does not yet resolve live definitions inside placement or simulation; it establishes the flag, the checksum, and the save identity boundary. The base layer is empty here because the built-in content is not expressed as documents yet.

Three CLI tests cover the marker and checksum, an unknown pack, and `--live-pack` without `--content-packs`; one unit test covers the four identity comparisons.


## Live content in the authoritative world (2026-12-04)

The world can hold the resolved live pack as process-only state (`runtime_content`), installed by the listener after startup. The field is never saved and is excluded from `checksum`.

- `content_definition { kind, id }` is a read-only Viewer command for `materials | props | rooms | recipes | buildings | tech`. It returns `{ kind, id, found, source, name, pack_id, pack_version, definition }`, where `source` is `"live"` when the live pack defines the id, `name` is the definition's localization key, `pack_id`/`pack_version` identify the active live pack, and `definition` is the full authored definition serialized by the shared core `RuntimeContent::definition_value` helper with deterministic sorted keys (the same shape as the bridge). Missing ids or no live pack return `found:false` with `source`, `name`, `pack_id`, `pack_version`, and `definition` all `null`; legacy summary payloads without the new fields decode with those fields `null`. An unknown kind is rejected with `content.definition_kind`; the transport-only session rejects the command with `content.definition_unavailable`.
- The read never advances the tick, mutates a store, or changes the checksum.
- Blueprint dependency resolution accepts the live pack's manifest id as a `mod` provider in addition to the active content registry, and the live pack id is appended to the active id set for package validation. A package that requires an unknown mod still fails closed with `blueprint.missing_dependency`.
- Placement pricing now consults live material `cost_per_litre` values through `core_city::pricing` and `core_blueprint::estimate_material_cost`; the authoritative server recomputes the table and overrides a forged authored cost. The Godot bridge mirrors the same derivation in `world_blueprint_info`, `world_validate_placement`, `zone_growth_plan`, and `world_place_blueprint` (with additive `pricing_source` and validation `material_cost`, and `blueprint_package_invalid` refusal for unpriced/invalid tables). Footprints, prop/room/building costs, production, and simulation still use base or authored values.

## Bridge live content (2026-12-04)

The bridge can resolve and hold one live pack beside its older registry wrapper, without applying it to rendering or simulation:

- `load_live_content(dir, pack_id)` discovers the directory, finds exactly that pack, merges its documents, builds a `RuntimeContent` over an empty base, and returns `{"status":"ok","pack_id":...,"pack_version":...,"definitions":N,"checksum":"blake3:<64hex>"}`. An unknown pack is `content.live_pack_missing`; loader/merge errors keep their own `content.*` codes.
- `live_content_json()` returns the held identity under `"live"`, or `"live":null`.
- `clear_live_content()` clears the slot and returns `"live":null`.
- `content_definition_json(kind, id)` reads `materials|props|rooms|recipes|buildings|tech` and returns `{status, kind, id, found, name, source, pack_id, pack_version, definition}`: `name` is the localization key, `source` is `"live"` when found, `pack_id`/`pack_version` identify the held pack, and `definition` is the full authored definition object serialized from the core struct via `RuntimeContent::definition_value` with deterministic sorted keys. Missing IDs or no/cleared live pack return `found:false` with `name`, `source`, `pack_id`, `pack_version`, and `definition` all `null`; an unknown kind is `content.definition_kind`. Reads are read-only and poisoned-lock safe.
- `content_live_packs_json(dir)` is a read-only live-pack catalog for the mod-manager selection surface: it validates an absolute mods root without `..`, refuses symlink escapes, builds each candidate through the same shared `RuntimeContent` path as `load_live_content` without touching the held slot, and returns deterministic entries sorted by pack ID with `id`, `version`, `namespace`, bounded `path`, `status`/`valid`, total `definitions` and per-kind `counts`, canonical `blake3:` `checksum`, and `code`/`message` on invalid entries. Duplicate IDs fail closed as `content.duplicate_id`; the payload has `status`/`format_version`/`count`/`valid`/`invalid`/`truncated`/`omitted`/`entries`/`errors`, caps at 256 entries, and keeps stable root errors (`invalid_content_path`, `content.directory_missing`, `content.not_a_directory`, `content.io`). It never locks or mutates the live slot, world, industry, saves, or checksums and survives a poisoned lock.
- `content_definitions_json(kind, namespace, after, limit)` is the bounded read-only batch listing over the held `live_content` slot: empty `kind` selects all six kinds in canonical `(kind, id)` order, `namespace` filters by active pack-id/namespace or definition-id prefix, `after` is an exclusive `"<kind>:<id>"` cursor, and `limit` 0 uses 50 while values above 200 clamp to 200. Each `entries` item is built by the same helper as `content_definition_json` (exact `status`/`kind`/`id`/`found`/`name`/`source`/`pack_id`/`pack_version`/`definition` parity). Top-level strict JSON has `status`/`format_version`/`kind`/`namespace`/`kinds`/`pack_id`/`pack_version`/`checksum`/`total`/`count`/`limit`/`after`/`truncated`/`next_after`/`entries`; no held pack returns `status:"ok"` with null pack fields and zero entries. Negative limits, unknown kinds, over-long/control filters, and malformed/unknown cursors return stable `content.definition_limit`/`content.definition_kind`/`content.definition_namespace`/`content.definition_cursor` errors; reads never mutate the slot/world/checksums and survive a poisoned lock.

The slot is process configuration: loading or clearing a world does not clear it, and the bridge uses these definitions for content-definition reads, dependency resolution, and live placement pricing only; meshes, footprints, other building costs, and simulation still use base or authored values. World-scene resource overrides remain the separate `resource_pack` path.

### Implementation status (2026-12-04)

The read surface is shipped on both sides: the authoritative world exposes `content_definition` and uses the live pack id for dependency resolution (#678), and the bridge exposes `load_live_content` / `live_content_json` / `content_definition_json` / `content_definitions_json` / `clear_live_content` (#680). Since Wave 104 the bridge's `content_definition_json` exposes the structured `definition` for all six kinds with provenance and null missing shapes, sharing `RuntimeContent` kind/name/value helpers with the server; `scripts/smoke_content_definitions.sh` (`CONTENT_DEFINITIONS status=ok checks=869 kinds=6 fields=1 missing=1 bad_kind=1 empty=1 clear=1 readonly=1 batch=1 filter=1 page=1 bounds=1 deterministic=1`) and the `godot_ext`/`core_city`/`townsmith-server` content-definition tests cover it. The runtime-content benchmark is pinned in [[15 - Benchmarks]] (#679). Wave 105 makes the authoritative server reply structured too: `ServerMessage::ContentDefinition` adds `pack_id`, `pack_version`, and `definition` (all serde-defaulted/null when absent/found:false, legacy payloads decode unchanged) using the same shared core helpers and pack identity, covered by `cargo test -p townsmith-server content_definition` (six kinds, Viewer read-only, missing/no-pack, legacy protocol decode). The opt-in debug MP client path `--content-definition-script "kind:id;..."` (or repeatable `--content-definition kind:id`) sends queries one at a time after welcome, validates the structured fields and exact `copper:age` authored values, expects server `content.definition_kind` refusals for unknown kinds, and prints `MP_CONTENT_DEFINITION status=ok queries=8 found=6 missing=1 bad_kind=1 fields=1 pack=copper:age pack_version=0.1.0 checksum=1b2a5b601a734d37` before the unchanged road/interest flow (`frames_sent=18 frames_received=20`, tick/checksum pins unchanged); `scripts/smoke_mp_content_definition.sh` runs it twice against a live `copper:age` server with seven fail-fast probes and requires identical markers (`MP_CONTENT_DEFINITION_SMOKE status=ok runs=2 queries=8 found=6 missing=1 bad_kind=1 failfast=7 checksum=1b2a5b601a734d37 tick=6 world_checksum=6a238e448b0d0d76 commands=18`). Wave 105 also adds the read-only bridge catalog `content_live_packs_json` with runtime checksum parity and per-entry errors, covered by `cargo test -p godot_ext content_live_packs` and the twice-run `scripts/smoke_live_pack_catalog.sh` (`LIVE_PACK_CATALOG status=ok checks=79 packs=2 valid=2 invalid=0 parity=1 errors=1 empty=1 readonly=1 deterministic=1`), plus the bounded definition listing `content_definitions_json` with filter/pagination parity, covered by `cargo test -p godot_ext content_definitions` and the extended twice-run `scripts/smoke_content_definitions.sh`.

Live material prices are consumed by authoritative placement costs (base-only saves stay byte-identical) and the bridge mirrors the same pricing in info/validation/zone-growth previews/placement (`live_pack_pricing*` Rust unit tests); footprints, production, prop/room/building costs, and simulation are not. The save identity (outer v3) and the startup mismatch checks are unchanged; the placed-live-building save/load roundtrip and mod-manager selection landed in Wave 105 (below; profile-local persistence and world activation, with catalog discovery and bounded definition-listing foundations via `content_live_packs_json` and `content_definitions_json`), while migration fixtures remain open.

## Live-pack placed-building save/load roundtrip (2026-12-25)

`townsmith-server --live-roundtrip-smoke` places a 1,000-litre blueprint in a `copper:age` world, deriving its `material_cost` of `300.0` from live `materials.json` (authored `1,000.0` ignored) and creating a construction site with `cost_total=300.0` and the first Survey installment `9.0` charged to the treasury. It saves through the real atomic `.tmp`/rename path (`ServerWorld::save_to`) with outer v3 content identity (`format_version: 3`, `pack_id=copper:age`, `pack_version=0.1.0`, `documents_checksum=blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0`), reloads with the same live pack via `ServerWorld::load_from_content_checked`, and asserts byte-identical resave JSON plus unchanged placement record/view/checksum, construction site, treasury, content identity, and world checksum (`fb09e8522bada50d`). Strict load without the live pack fails closed with `save.content_missing`; the opt-in read-only inspection path retains the saved identity and refuses saves and mutating commands with `content_read_only` without changing the save bytes or world state; a different live-pack identity fails with `save.content_mismatch`; and a base-only save fails with `save.content_identity_missing` while still round-tripping on a base-only server. `crates/server/tests/live_roundtrip.rs` covers the scenario deterministically (`cargo test -p townsmith-server --test live_roundtrip`), and `scripts/smoke_live_pack_roundtrip.sh` runs the CLI twice and requires identical output: `LIVE_PACK_ROUNDTRIP status=ok pack=copper:age placed=1 cost=1 site=1 treasury=1 save=1 reload=1 placement=1 identity=1 missing=1 readonly=1 mismatch=1 base=1 checksum=fb09e8522bada50d content=blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0`.

## Mod-manager live-pack selection (2026-12-25)

`godot/mod_manager.gd` appends a **Live pack (single-player)** section fed read-only by `content_live_packs_json(dir)`: None (base) plus every valid catalog entry are focusable rows (id/version/namespace/definitions and per-kind counts), invalid entries are disabled with their code/message, and selecting a row previews the effective identity or refusal. **Apply live pack** persists the profile-local choice atomically in the active profile's existing settings file (`user://settings.cfg` or `user://profiles/<id>/settings.cfg`) under `[live_pack]` (`version=1`, `pack_id`, `pack_dir`; None stores empty id/dir) and activates the bridge `load_live_content`/`clear_live_content` slot; **Cancel** restores the staged row to the persisted choice without writing. `MenuSettings.save_to` preserves the unrelated `[live_pack]` section, settings export/import still covers only the 30 MenuSettings-owned keys, and invalid/missing selections refuse without writing or mutating the active slot. New controls join the focus ring (`live_pack`, `live_apply`, `live_cancel`), mirror under RTL with LTR data, replay Dark/Light/High-contrast roles, and use bounded EN/DE/pseudo a11y strings (`base.ui.mod_live_pack.*`; then-current `docs/16` floor 7638, now 7982).

`world_placement.tscn` applies the persisted selection after CLI parsing and before world/UI setup: explicit `--live-pack-dir/--live-pack-id` win without rewriting the profile; otherwise the profile `[live_pack]` choice calls `load_live_content` (or `clear_live_content` for None) and prints `WORLD_LIVE_PACK_SELECTION status=ok ...`. A missing/invalid persisted pack fails clearly with `WORLD_LIVE_PACK_SELECTION status=error code=... reason=...` and exits before UI/ghost creation, leaving the profile file and any save untouched. No world-save schema changed: bridge D-034/v2 content identity and `world_load_content_checked` fail-closed verification plus the existing content-mismatch flow remain as before (the document-layer live slot is process configuration). The live-pack section also carries a focusable localized **Content browser** launch button (`base.ui.mod_live_pack.browser*`, focus id `open_browser` after `live_cancel`) that opens `res://content_browser.tscn` (or an injectable test callback) over the held bridge live pack; it never edits content, saves, or settings, mirrors under RTL with LTR text, and fits the 200% layout audit in the updated two-row action stack. Twice-run evidence: `LIVE_PACK_SELECTION status=ok checks=135 catalog=1 invalid=1 persist=1 cancel=1 clear=1 reload=1 refuse=1 profile=1 theme=1 rtl=1 focus=1 i18n=1 browser=1 readonly=1` and `WORLD_LIVE_PACK_SELECTION_SMOKE status=ok ... mode=persisted|cli|base ... strict=1 checksum=<16 hex>` (`scripts/smoke_live_pack_selection.sh`, registered; `docs/100` B-332).

## Read-only content browser panel (2026-12-26)

`godot/content_browser.tscn` + `godot/content_browser.gd` add a standalone read-only browser over the held live pack. It is a Control-rooted scene (`godot --path godot res://content_browser.tscn [-- --page-size N --locale de]`, with `configure()`/locale hooks for later world/profile launch) that calls only the real `TownsmithCore` bridge reads `content_definitions_json(kind, namespace, after, limit)` and `content_definition_json(kind, id)`. It never calls `load_live_content` or `clear_live_content`, never writes a world/save/profile/settings file, and renders a clean `bridge_unavailable` error state when the class or method is missing.

- **Kinds and paging.** All (`""`) plus the canonical six kinds (`materials`, `props`, `rooms`, `recipes`, `buildings`, `tech`) are focusable buttons; selecting one resets the cursor/back-stack and reads page 1. The deterministic page size defaults to 50 and clamps to `1..=200` (`configure({page_size})`, `set_page_size()`, `--page-size`). Next/Previous walk an explicit back-stack of exclusive `<kind>:<id>` cursors from the batch payload's `next_after`/`truncated` fields (never a `count == limit` guess), so short pages and exact-limit pages disable Next correctly and pages concatenate with no duplicates or loss. Returned entries are validated against canonical `(kind, id)` order.
- **Rows and details.** Each row renders kind, id, name key, source, and pack id/version verbatim. Selecting a row reads the single-definition parity payload (`content_definition_json`) and shows kind/id/name/source/pack provenance plus the normalized sorted-key authored `definition` JSON (display bounded to 1,600 chars, tooltip bounded to 4,096, full structure preserved in the tooltip for normal definitions). Missing entries (`found:false`), empty results with a live pack, base content with no live pack (`status:ok`, null pack fields, zero entries), unknown kinds and bridge error envelopes (`status:error`, stable code/message) each show a distinct visible state without inventing rows.
- **Pack header.** Displays `pack_id`, `pack_version`, the live content checksum from the batch payload, and page/count/total/limit info, or the explicit `Base content (no live pack)` state; ids, keys, checksums, and detail text stay LTR-readable under RTL.
- **Search/filter.** A focusable `LineEdit` (`search.placeholder`/tooltip/a11y name+description under `base.ui.content_browser.*`) filters the current kind (All + six) across the whole live pack using deterministic bridge cursor paging (200-entry bridge pages) up to a bounded cap of 1,024 scanned entries, never an unbounded loop. The query is whitespace-trimmed, case-insensitive, and matched over id, kind, name key, pack/version, source, and the definition JSON value; canonical `(kind, id)` order is preserved. Cap stops with the bridge still truncated set `search_truncated` and replace the page status with the localized `page.status_search_truncated` cap message (never silent loss). Changing kind relinks the active query and resets paging, changing search resets paging, empty search restores the original bridge-paged behavior, and Clear/Escape conventions are predictable. The field participates in `ui_focus.gd` (`UiFocus.has_text_input_focus`) so global shortcuts/panel keys never fire while typing; snapshot fields (`search`, `search_active`, `search_count`, `search_scanned`, `search_pages`, `search_truncated`, `search_cap`) and polite a11y page-status text are deterministic. Scan page/cap test hooks are clamped to 1..200 / 1..1,024.
- **Copy + Export TSV.** Focusable Copy and Export TSV actions join the focus ring (`search`, `clear`, `copy`, `export`) and serialize the current deterministic filtered result set (kind + namespace + search; not just the visible page) in canonical `(kind, id)` order with fixed columns `kind`, `id`, `name`, `source`, `pack_id`, `pack_version`, `definition`, `—` for missing values, and safe escaping of backslash/tab/CR/LF. Copy builds the same TSV and uses an injectable `clipboard_seam(text)->bool` test hook matching `resource_packs.gd`; the real clipboard is used only when available and headless/unavailable/refused reports honest `unavailable` status without claiming copied. Export is the only filesystem write: it atomically writes `user://exports/content_browser.tsv` (injectable directory/override) through a `.tmp` sibling + rename with 1,024-row / 1 MiB caps and explicit localized `no_rows`, `rows_cap`, `bytes_cap`, `mkdir_failed`, `open_failed`, `write_failed`, `rename_failed` failures; status/live text is bounded to 120 chars and shows only the basename. Live content, worlds, saves, settings, profiles, and `mods.cfg` are never modified.
- **Mod-manager entry.** The mod manager's live-pack section has a focusable localized **Content browser** button (5 new `base.ui.mod_live_pack.*` keys; 57 keys total; current world floor 7982) that opens `res://content_browser.tscn` via `open_content_browser()` (injectable callback seam in tests) over the bridge's held live pack; `open_browser` joins the focus ring after `live_cancel`, mirrors under RTL with LTR text, and fits the 200% action layout (pack rows clip/ellipsize, action buttons stack into two rows). It remains read-only and changes no save/settings.
- **Localization/a11y/theme.** All player-facing labels, statuses, empty/error/help copy, tooltips, and accessibility names/descriptions are localized EN/DE under `base.ui.content_browser.*` (132 keys; current `scripts/check_locale.sh` world floor 7982). Dynamic accessibility names/descriptions are clipped to 120 chars; list, details, page status, search, action status, error, pack header, and focus carry names/descriptions/live regions. The root mirrors through `UiDirection.apply_root()` with LTR data values and restores exact LTR geometry; colors use `UiTheme` token roles with Dark/Light/High-contrast replay; there are no animations or timers and the layout fits the 960×540 logical 200% viewport in EN/DE/pseudo.
- **Read-only evidence.** `godot/content_browser_smoke.gd` + `scripts/smoke_content_browser.sh` (registered in `scripts/run_standalone_ui_smokes.sh`, two identical isolated runs) seeds `content/mods` `copper:age` through the real bridge, covers the no-pack floor, all kinds/parity, paging/exact-limit/short pages, multi-page whole-kind search/trim/matching/cap truncation/InputEventKey isolation, Copy/Export TSV rows/escaping/missing markers/scope/headless refusal/bounds/atomic overwrite/IO failures and allowed-file-only isolation in an injected temp export dir, mod-manager launch entry and 200% layout, missing/empty/error/bridge-unavailable states, read-only response/file checks, clear-to-base, EN/DE/pseudo bounds, RTL geometry restore, focus/gamepad/keyboard flow, theme replay, and 200% layout: `CONTENT_BROWSER status=ok checks=839 pack=copper:age version=0.1.0 kinds=6 all=11 parity=1 paging=1 search=1 copy=1 export=1 missing=1 empty=1 error=1 readonly=1 a11y=1 rtl=1 layout=1 locale=1` and `CONTENT_BROWSER_SMOKE OK` (docs/100 B-343).

## World-scene live pack opt-in (2026-12-25)

`world_placement.tscn` accepts `--live-pack-dir <abs> --live-pack-id <id>` (both required together, no aliases) and calls the bridge's `load_live_content` before world/UI/ghost setup. Success prints `WORLD_LIVE_PACK status=ok pack=<id> version=<v> definitions=<n> pricing_source=live`; missing/invalid arguments fail fast with `WORLD_LIVE_PACK status=error code=invalid_live_pack_args reason=<reason>`, and an unknown/bad pack exits nonzero with the bridge `content.*` code and `reason=load_failed` without creating world/UI state. Absent flags are a base-only no-op.

The HUD shows the localized active live-pack identity, the armed placement-preview cost row appends the localized live-pack price tag when `pricing_source == "live"`, and an unpriced/invalid material clears the ghost/preview card and surfaces the full bridge `blueprint_package_invalid` refusal in the placement modal while blocking placement (no store or treasury mutation). Runtime `load_live_pack`/`clear_live_pack` refresh cached info, ghost, card, and HUD so switching/clearing never leaves a stale authored or live cost. `scripts/smoke_world_live_pack.sh` drives the real scene twice (same marker/output/checksum), checks live preview/UI/charge/site/treasury, forged authored override, unpriced refusal, clear/revert, EN/DE strings and fail-fast CLI errors, and is registered in the standalone UI smoke list (`WORLD_LIVE_PACK_SMOKE status=ok checks=<n> loaded=1 identity=1 ghost=1 ui=1 charge=1 forged=1 unpriced=1 cleared=1 revert=1 i18n=1 readonly=1 checksum=<16 hex>`).

## Offline save/content identity check (2026-12-29)

`townsmith-content save inspect <save.json> --content-dir <dir>` validates a save's recorded live content identity against an on-disk directory without loading a world or modifying the save. Without `--content-dir`, `save inspect` output is unchanged (text and `--json`).

```bash
# One pack directory (mod.json / *.mod.json at its root)
townsmith-content save inspect /srv/townsmith/world.json \
  --content-dir /srv/townsmith/content/mods/copper-age

# --content-packs-style directory; selects the pack id recorded in the save
townsmith-content save inspect /srv/townsmith/world.json \
  --content-dir /srv/townsmith/content/mods --json
```

The directory may hold one pack (`mod.json` or exactly one `*.mod.json`) or pack subdirectories in the `--content-packs` layout. Manifest parsing, document loading, the `(kind, id)` merge, reference validation, and the canonical `blake3` `documents_checksum` reuse the same `core_city` helpers as the server (`ContentPack`, `merge_content_documents`, `RuntimeContent`). Nothing is downloaded, executed, or written; manifest and document size limits remain in force.

- **`status=ok`**: reason `matched` (saved and resolved pack id, version, and checksum agree) or `base_only` (base-only save and a directory with no packs).
- **`status=missing`**: reason `content_dir_missing` (`content.directory_missing`), `manifest_missing` (`content.manifest_missing`), or `pack_missing` (`save.content_missing`) when the save requires a pack not present in the directory.
- **`status=mismatch`**: reasons `version_mismatch` / `id_mismatch` / `checksum_mismatch` (`save.content_mismatch`), `base_only_with_pack` (`save.content_mismatch`), `invalid_saved_identity` (`save.invalid_content_identity`), `ambiguous_pack` (`content.duplicate_id`), `ambiguous_manifest` (`content.ambiguous_manifest`), `invalid_manifest` (`content.invalid_manifest`), `manifest_not_utf8` / `manifest_not_file` / `manifest_too_large`, `content_dir_not_directory` (`content.not_a_directory`), `content_unreadable` (`content.io`), or `invalid_content` with the underlying `docs.*`/`runtime.*`/`content.*` code. A single-pack directory whose id differs is `id_mismatch`; a multi-pack directory with no matching id is `pack_missing`; duplicate ids are `ambiguous_pack`.

Text output appends one deterministic line after the usual `SAVE_INSPECT` report:

```text
SAVE_CONTENT status=ok reason=matched code=- dir=/srv/townsmith/content/mods saved_pack_id=copper:age saved_version=0.1.0 saved_checksum=blake3:... resolved_pack_id=copper:age resolved_version=0.1.0 resolved_checksum=blake3:... detail=-
```

`--json` keeps the existing inspection object and adds a `content_check` object with `status`, `reason`, `code`, `content_dir`, `saved`, `resolved` (each `{pack_id, pack_version, documents_checksum}` or `null`), and `detail`. Exit codes: `0` on `ok`, `1` on `missing` or `mismatch` after printing the report (the inspection itself still prints `status=ok`), `2` for option usage errors. The save file and its directory are untouched.

Tests: `crates/content_cli/src/save.rs` unit tests cover matches in both layouts, version/checksum/id drift, missing directory/manifest/pack, base-only vs pack, malformed/ambiguous manifests and packs, invalid documents, malformed saved identities, and unicode paths; `crates/content_cli/tests/save_inspect_content.rs` covers CLI JSON/text output, exit codes, usage errors, unicode paths, unchanged save bytes/entries, read-only behaviour, and backward-compatible output without the flag. Run `cargo test -p townsmith-content`.

## Local client content-mismatch screen (2026-12-29)

`content_mismatch_screen.gd` keeps its multiplayer `set_failure` mode and adds a
read-only local-save mode (`set_local_failure`) for a missing, mismatched, or
malformed live content pack. It names the failing code/reason, states the safe
resolution (install the matching pack, try again, or start a new world), never
downloads/substitutes/remaps/saves content, and never writes the save file.
Retry only emits a request for a no-write reload/return; close/Back and
Esc/B return safely. The panel exposes localized EN/DE labels, focus/live
accessibility metadata, and Enter/A + Esc/B handling.

The world scene routes local `world_load` content failures (`content.*`,
`content_*`, `save.content_*`, `save.invalid_content_identity`) and read-only
save refusals (`content_read_only`) to this panel instead of the generic load
error. A menu-started failure hands `AppState.menu_content_failure` back to
the main menu, which shows the same panel over the menu; retry re-hands the
selected slot for another strict no-write load, and close returns to the menu.
While the panel is open the world freezes its process loop/autosave and ignores
hotkeys. `mod_manager.gd` also uses the local mode for its saved-world refusal.

`scripts/smoke_local_content_mismatch.sh` drives the real component twice
headless (no display, bridge, saves, or profiles) across missing/mismatch/
malformed/non-content states, buttons, keyboard/pad, and EN/DE a11y, printing
`LOCAL_CONTENT_MISMATCH status=ok checks=<n> missing=1 mismatch=1 malformed=1 valid=1 a11y=1 input=1 checksum=<8 hex>` and `LOCAL_CONTENT_MISMATCH_SMOKE OK`.

## Server read-only missing-content mode (2026-12-31)

`townsmith-server --accept-missing-content` is the D-035/Q-129 server opt-in for inspecting a content-bound save whose recorded live pack is missing or mismatched. Strict loads are unchanged and remain fail-closed (`save.content_missing`, `save.content_mismatch`, `save.content_identity_missing`, format/version checks). With the flag, `ServerWorld::load_from_content_checked` loads the ordinary stores/terrain read-only, keeps the recorded content identity for diagnostics without resolving, remapping, substituting, or dropping unknown IDs, and does not install a mismatched `runtime_content`. Startup reports `SERVER_CONTENT_READ_ONLY status=ok mode=read_only content_read_only=true reason=missing|mismatch pack=<id> version=<v> checksum=<blake3:…>`. Every save refuses with `content_read_only`; mutating protocol commands reject the same code; `advance_day` is a no-op; base-only and matching live-pack worlds remain read-write and byte-identical. The exact simulation freeze list is recorded below.

## Read-only simulation freeze list (Q-129)

> [!info] Scope
> This is the code-grounded freeze list for a world opened without its recorded content pack. Two surfaces implement D-035: the authoritative server (`--accept-missing-content`) and the Godot bridge (`world_load_content_checked(..., true)`). **Hard refusal** means the call returns the stable `content_read_only` code; **silent no-op** means the call succeeds but changes nothing.

### Authoritative server (`crates/server`)

`ServerWorld::load_from_content_checked` sets `content_read_only` from `ContentLoadMode::ReadOnlyMissing` / `ReadOnlyMismatch` (`crates/server/src/save.rs`, `content_load_mode`). The flag is process state only: it is never persisted (`world.rs`, `set_content_read_only`) and a rollback transplant deliberately preserves it (`world.rs`, `apply_rollback_save`). The command gate lives in `ServerWorld::evaluate` and applies to both the socket path (`apply_session_decided`) and the in-process `apply` API.

| System | State in read-only world | Enforced by (file/code) | Refusal code | Notes |
|---|---|---|---|---|
| Simulation tick (`advance_day` / `tick`) | **Frozen: silent no-op** | `crates/server/src/world.rs` `advance_day` early-returns `idle_tick()` when `content_read_only` | none | Returns the current ledger; no tick, day, treasury, or checksum change |
| Time control (`time_control`: pause/resume/step/speed) | **Frozen: hard refusal** | `world.rs` `command_mutates_read_only_world`, gate in `evaluate` | `content_read_only` | `step` is the only other caller of the private `advance_unpaused` |
| Time vote (`time_vote`: call/yes/no/cancel) | **Frozen: hard refusal** | same | `content_read_only` | No vote can open or resolve |
| Economy day / treasury / loans | **Frozen** through `advance_day` | `world.rs` `advance_day` | none | `idle_tick` still reports balance and debt |
| City tax rates (`set_tax`) | **Frozen: hard refusal** | `command_mutates_read_only_world` | `content_read_only` | Also one of the paths that increments the tick |
| Settlement mutations (`found_settlement`, `settlement_invite`, `settlement_set_role`, `settlement_remove_member`, `settlement_claim`, `settlement_rename`, `settlement_transfer`, `settlement_set_tax`, `settlement_release`) | **Frozen: hard refusal** | same | `content_read_only` | |
| Road network (`place_road`) | **Frozen: hard refusal** | same | `content_read_only` | |
| Placements (`place_blueprint`, `move_building`, `edit_placement_voxels`) | **Frozen: hard refusal** | same | `content_read_only` | |
| Blueprint locks (`blueprint_lock`, `blueprint_unlock`) | **Frozen: hard refusal** | same | `content_read_only` | Advisory and in-memory; `server_status` may still expire old locks |
| Construction progression | **Frozen transitively** | The server has no autonomous construction advance; the store changes only through the refused placement commands | `content_read_only` | Loaded sites remain visible in snapshots |
| Population, employment, building counts | **Not simulated**: static aggregates loaded from the save | No assignment in `world.rs`; read through `snapshot` / `server_status` | n/a | |
| Jobs, utilities, civic services | **Not simulated** on the server | `advance_day` documents that v0 has no utility or civic sites; `tick_with_infrastructure(..., 0, 0)` | n/a | The bridge simulates these |
| Saves (manual, disconnect, autosave, shutdown, rotating) | **Frozen: hard refusal** | `crates/server/src/save.rs` `to_save_json_pretty` returns `SaveError::ContentReadOnly`; `listen.rs` `persist` prints the failure | `content_read_only` | No `.tmp`/`.bak` residue. A configured `--save` makes the disconnect save return an error, and a shutdown save exits 1; autosave cannot trigger because the tick never advances |
| Journal rollback (`journal_rollback_preview`, `journal_rollback_apply`) | **Frozen: hard refusal** | `crates/server/src/listen.rs` `handle_rollback` guard | `content_read_only` | `apply` is also in the command refusal set |
| Journal append | **Not frozen** | `listen.rs` `append_journal` has no read-only check | n/a | Observation log, not world state |
| Chat (`chat`) | **Available** | Not in the refusal set; `world.rs` `apply_chat` | n/a | In-memory ring, never saved, not in the checksum |
| Chat history (`chat_since`) and interest view (`set_interest`) | **Available** | Not in the refusal set | n/a | Per-session/view state, not in the checksum |
| Reads (`server_status`, `player_list`, `settlement_list`, `settlement_at`, `blueprint_locks`, `placement_edits`, `audit_log`, `content_definition`) | **Available** | Not in the refusal set | n/a | `server_status` can lazily expire advisory locks |
| Session lifecycle (`hello`, `auth_join`, `resume`, `ping`, `logout`, `disconnect`) | **Available** | Not in the refusal set | n/a | A hello still registers a player in memory, but no save can persist it |
| Operator actions (`kick`, `ban`, `unban`, `ban_ip`, `unban_ip`, `list_bans`) | **Available** | Handled by the listener, never the world evaluator | n/a | Change sockets and ban sidecars, not world state |
| Runtime live content | **Not installed** | `crates/server/src/main.rs` installs `runtime_content` only when `!world.is_content_read_only()` | n/a | The recorded save identity stays for diagnostics |

The heartbeat reports `kind=read_only` with the retained saved identity (`listen.rs`, `heartbeat_sample`), never served `live` content. `crates/server/tests/accept_missing_content.rs` pins the load/refuse contract, `journal_rollback_listen.rs` pins the rollback refusal, and `status_identity.rs` pins the heartbeat identity.

### Godot bridge (`crates/godot_ext`)

`world_load_content_checked` records the flag and reports `content_read_only` in its result (`crates/godot_ext/src/lib.rs`, `world_load_impl`). Every world/simulation `#[func]` mutator now checks it through the shared `content_is_read_only` / `refuse_content_read_only` / `refuse_content_read_only_json` helpers before touching stores, checksums, save bytes, RNG, or undo stacks; refusals keep the method's native result shape (`VarDictionary {ok:false,error_code:"content_read_only",error:…}`, bool `false`, or JSON `{ok:false,error_code:"content_read_only",error:…}`). The headless contract is `scripts/smoke_content_read_only_freeze.sh` (107-mutator table, reads/previews, save refusal, clear guard, mismatch/matching reload, and base-world mutation) plus `crates/godot_ext/src/content_read_only_freeze.rs` unit tests.

| System | State in read-only world | Enforced by (file/code) | Refusal code | Notes |
|---|---|---|---|---|
| Saves (`world_save`, `world_save_with_library`, async `world_save_prepare`; `world_save_start`/`poll` only act on prepared data) | **Frozen: hard refusal** | `lib.rs` `world_save_impl` / entry guards | `content_read_only` | Every save entry point shares this guard; no `.tmp`/`.bak` residue or file bytes change |
| Placement/world mutators (`world_place_blueprint`, `world_move_placement`, `world_clear_placements`, `world_remove_placement`, `edit_placement_voxels`, bulldoze/batch/undo, repair/all, upgrade, road bulldoze) | **Frozen: hard refusal** | shared `lib.rs` mutator guards | `content_read_only` | `world_clear_placements` returns `false`, preserving placements, identity, checksums, and the flag; only a writable clear resets identity/flag |
| Roads, lots, settlements, players | **World mutations frozen: hard refusal** | shared `lib.rs` guards | `content_read_only` | `road_add*`, set/remove/reverse/clear; `lot_add/remove/clear`; `settlement_found/clear/remove/rename/claim/invite/set_role/remove_member/transfer/release/set_tax`. Local `players_register/list/find` remain available as bridge-local session metadata (never saved, no world checksum) |
| Construction, weather clock, population, named lifecycle, materialization step, achievements claim | **Frozen: hard refusal** | shared `lib.rs` guards (`*_tick`, configure, set_rate/crew/materials, time scale, clear, claim) | `content_read_only` | Weather `weather_sim_configure` and all tick/step mutators refuse; `weather_sim_state`/`weather_sim_for_day` stay read-only |
| Economy, industry, utilities, services, waste, tourism, land value, fire, health, crime, transit, research, events | **Frozen: hard refusal** | shared `lib.rs` guards (ticks, site/policy/line/schedule/cancel/unlock/borrow/repay/tax/clear) | `content_read_only` | Loaded stores remain visible; no tick, charge, refund, or site change |
| District policies, zones, terrain, terraform, pedestrians/footpaths, undo stacks | **Frozen: hard refusal** | shared `lib.rs` guards (policy CRUD, paint/erase, terrain edit/clear, terraform apply/undo, pedestrian add/remove/undo/clear/tick) | `content_read_only` | Terraform, bulldoze, and pedestrian undo stacks are untouched on refusal |
| Reads, checksums/counts, layout/catalog/info, previews/validation/quote, cache-only clears | **Available** | no refusal in read paths | n/a | `world_placements`, `*_checksum`, `*_state`, `city_summary`, previews (`world_validate_*`, `repair_preview`, `world_bulldoze_preview`, `upgrade_preview`, `pedestrian_quote`, `terraform_preview`), and cache clears (`route_cache_clear`, `road_graph_cache_clear`, `movement_cache_clear`, `materialization_clear`) stay available. State reads that previously refreshed or lazily opened persistent stores (`utilities_state`, `services_state`, `research_state`, `fire_state`, `achievements_state`, `named_citizens_state`, `named_citizens_for`) evaluate copies/fallbacks when read-only so no persisted store, checksum, or save state changes |
| World load/reload (`world_load`, `world_load_content_checked`, `world_load_with_library`) | **Available** | normal load paths | n/a | Strict loads stay fail-closed; `accept_missing_content = true` re-enters read-only; an exact matching pack load clears the flag and restores writes |
| Non-world authoring/runtime state (content registry/live content, blueprint library insert/remove, editor volume/package save, local player address book, starter package cache) | **Available** | no world guard | n/a | These do not mutate the loaded world save, stores, or checksums; content registry/live pack changes do not clear read-only or rebind the open world (Q-130) |

### Client UI (`godot`)

| Surface | State in read-only world | Enforced by | Refusal code | Notes |
|---|---|---|---|---|
| Content mismatch screen | **Available, display-only** | `godot/content_mismatch_screen.gd` | n/a | Retry/close; never downloads, substitutes, remaps, or saves |
| World process loop while the panel is open | **Frozen: modal** | `godot/world_placement.gd` `_process` early return, `_autosave_should_write`, `_input` / `_unhandled_input` | n/a | A load-failure modal freeze, not a read-only world |
| Multiplayer client | **No dedicated read-only screen** | `godot/mp_client.gd` shows the mismatch screen only for a `content_hash.mismatch` hello reject | n/a | A `content_read_only` command reject has no dedicated UI |

### What is NOT covered by D-035 v1

- **Content hot-reload or pack switching.** The read-only flag clears only on a later exact load (server and bridge); `world_clear_placements` refuses while read-only. A writable `world_clear_placements` still clears identity/flag as before. There is no live rebind; pack adoption/switching is Q-130.
- **Mismatch repair or migration.** No download, install, remap, substitute, or drop. D-036/D-037 are Proposed with no loader code.
- **A player-facing read-only multiplayer screen.** The heartbeat/status `kind=read_only` is the only live signal today.
- **Persisting the mode.** `content_read_only` is process state, re-derived from the save identity on every load.
- **Server-side city simulation beyond the economy.** The server has no construction/population/jobs/utilities/services advance loop to freeze; those live in the bridge and the headless city loop.

## Offline save comparison (2026-12-31)

`townsmith-content save diff <save-a> <save-b> [--json]` is a read-only bounded comparison of two save files. It reports outer schema version, tick, population, recomputed checksum, content identity, all eight store sections (presence/version/count/raw value) and up to 64 raw JSON change paths (256-char path cap) across identical, differing, v1/v2/v3, mixed-version and blocked future saves. Inputs are capped at 512 MiB and never modified; malformed/missing inputs fail closed with stable `save.*` codes. A successful compare exits 0 with `changed=1` when differences exist; text emits `SAVE_DIFF`/`SAVE_DIFF_STORE`/`SAVE_DIFF_CHANGE`, and `--json` emits deterministic keys.
