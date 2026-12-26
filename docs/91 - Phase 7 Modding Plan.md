---
title: Phase 7 Modding Plan
project: Townsmith
status: active
updated: 2026-12-26
tags:
  - townsmith
  - modding
  - roadmap
  - content
---

# 91 — Phase 7 Modding Plan

> [!abstract] What this note is
> Phase 7 — Modding and resource packs — is **partial**. The content package, library, registry, deterministic loader, validator CLI, Copper Age example pack, core merge/conflict application, typed content documents (materials, props, rooms, recipes, buildings, tech), document-level merge and reference validation, resource-pack loader with a Godot texture-override preview, content CI gate, bridge pack list, and mod-manager panel exist. The panel has a local single-player pack selection and a profile-local single live-pack selection (Wave 105), but no reorder or multi-pack live control; footprints, production, prop/room/building costs and simulation do not consume live definitions, migration fixtures do not exist, and the script sandbox remains deferred. Wave 105 adds the read-only catalog (`content_live_packs_json`), bounded definition listing (`content_definitions_json`), structured server/MP definitions, CLI definitions, placed-building roundtrip, and selection/activation. This note is the dependency order for closing that gap. It does not replace [[06 - Modding and Resource Packs]], [[08 - Roadmap]] §3, or the ADRs in [[10 - Decisions]].

Related: [[06 - Modding and Resource Packs]], [[08 - Roadmap]], [[09 - Open Questions]], [[10 - Decisions]], [[87 - Save Schema Freeze]], [[89 - Phase 6 Exit Summary]].

## 1. Status

| Item | State |
|---|---|
| Implementation | **Partial.** Package format, content-addressed library, registry parser/modes, dependency provider, deterministic loader core, core merge/conflict application, typed content documents, document merge/reference validation, resource-pack loader plus a Godot texture-override preview, validator CLI, bridge pack list, and mod-manager panel exist. The merged documents are resolved in core and identified in save v3, and content definitions, dependency resolution, and placement pricing consume them on both server and bridge; footprints, prop/room/building costs, production, and simulation do not yet. The panel has local pack selection and a profile-local single live-pack selection UI, but no reorder/multi-pack live control; migration fixtures and the sandbox remain deferred. |
| Accepted decisions | D-006 (data-first namespaced content, 2026-12-03), D-027 `.tsbp` v1, D-034 content identity, D-035 (missing-pack inspection, 2026-12-03), D-042 registry modes, D-043 save freeze. D-036/D-037 (compatibility and content-ID migration) and D-044 (WASM sandbox) remain **Proposed** with explicit gates. |
| Open questions | Q-033 (Lua vs WASM vs both) has a **proposed** D-044 answer; Q-035 (simulation API surface), Q-036 (auto-download), Q-037 (native mods), and Q-038 (shader support) remain open. |
| Exit evidence | Three of four [[08 - Roadmap]] headless criteria are met: the Copper Age example pack (#645), resource-pack texture/UI overrides (editor/world palette plus data-only `voxel/tiles` with roughness/emissive and pack theme overrides; recorded target-hardware visual pass remains external), and a server rejecting mismatched content (D-034/D-035); the mod-manager surface exists with local and single live-pack selection. Compatibility/migration codes (D-036/D-037) remain Proposed with migration fixtures missing, and the script sandbox remains deferred. |

The Phase 7 foundation merges pack registries in core (`merge_packs`); the opt-in live-pack runtime now resolves one selected pack for content reads, dependency resolution, placement pricing, and save identity ([[93 - Live Content and Save Identity]]), while base-only worlds still run the built-in registry. Applying live definitions to footprints, production, non-placement costs, and simulation remains future work; the server stays authoritative and the save schema stays frozen.

## 2. Foundation already shipped

| Capability | Code | State |
|---|---|---|
| `.tsbp` package (zip + JSON + RLE + BLAKE3) | `crates/core_blueprint` | Accepted D-027, implemented |
| Content-addressed local blueprint library | `crates/core_blueprint/src/library.rs`, #298 | Accepted |
| Package dependency validation | #316, `core_blueprint` | Accepted |
| Content-pack identity in world saves | D-034, bridge v1 #313 | Accepted; outer v2 only when one pack is live |
| Registry parser and namespace/duplicate checks | `crates/core_city/src/content_registry.rs` (#400) | Accepted D-042 |
| Opt-in server registry modes and kind-aware lookup | `--content-registry`, `--check-content-registry` (#404/#410/#567/#571) | Accepted |
| Read-only bridge manifest reader | #405 | Accepted |
| Deterministic pack discovery + dependency order | `crates/core_city/src/content_loader.rs` (#634) | Merged |
| Typed content documents + reference validation | `crates/core_city/src/content_docs.rs` (#654/#660) | Merged; not applied to a world |
| Document merge | `content_merge::merge_content_documents` (#654) | Merged |
| Validator CLI `townsmith-content check/list/validate` | `crates/content_cli` (#639/#661) | Merged |
| Structured definitions CLI `townsmith-content definitions` (Wave 105) | `crates/content_cli/src/definitions.rs` | Merged; read-only base/pack/root listing with filters and strict JSON |
| Content comparison CLI `townsmith-content compare` (Wave 106) | `crates/content_cli/src/compare.rs` | Merged; read-only base/pack/root comparison with nested field diffs, pack identity/checksum, and bounded strict JSON |
| Resource texture-override preview | `godot/resource_packs.gd` (#655) | Merged; developer scene |
| Bridge content-pack list | `content_packs_json` (#657) | Merged |
| Bridge live-pack catalog | `content_live_packs_json` (Wave 105) | Merged; read-only discovery |
| Bridge live definition listing | `content_definitions_json` (Wave 105) | Read-only bounded batch from the held live slot |
| Mod-manager live-pack selection | `godot/mod_manager.gd`, `godot/live_pack_selection.gd` (Wave 105) | Merged; profile-local single live pack |
| Server startup content check | `--check-content-packs` (#659) | Merged; non-binding |
| Read-only mod manager | `godot/mod_manager.gd` (#656) | Merged; English-only developer scene |
| Core merge/conflict application | `crates/core_city/src/content_merge.rs` (#649) | Merged; not applied to a world |
| Resource-pack loader (core) | `crates/core_city/src/resource_pack.rs` (#648) | Merged; no Godot application |
| Content CI gate | `.github/workflows/ci.yml` `Content validation` (#650) | Merged |

The loader core is engine-agnostic: manifest parsing (`mod.json` or one `*.mod.json`), sorted discovery, Kahn ordering with stable ties, `id@version` pins, and `content.*` codes for missing/ambiguous manifests, duplicates, missing or version-mismatched dependencies, and cycles. It does not apply content to a world; `content_merge` merges registries in core only.

## 3. Implementation slices

Six slices, in dependency order. Each lands as its own worktree/PR with docs.

| # | Slice | Depends on | Test level | Exit evidence |
|---|---|---|---|---|
| 1 | Validator CLI (`check` / `list` / `validate`) | loader core | Unit + golden JSON | **Done.** `CONTENT_CHECK status=ok packs=N order=...` and `CONTENT_VALIDATE status=ok ... errors=0` on a fixture tree; deterministic error report on a broken tree. Wave 106 adds read-only `compare` (docs/92) |
| 2 | Copper Age example pack | validator | Golden | **Done.** `content/mods/copper-age` adds 3 materials, 3 props, 2 rooms, 1 recipe, 1 building, and 1 tech node; every reference resolves inside the pack and `townsmith-content validate` reports 19 definitions |
| 3 | D-036/D-037 review, then compatibility + content-ID migration | ADR review | Unit | **Reviewed; D-036/D-037 remain Proposed.** Live-pack runtime/selection and the offline D-056 rebind proposal exist, but accepted compatibility codes and migration fixtures do not |
| 4 | Resource-pack loader and load order | 1, 3 | Unit + Godot smoke | **Shipped (headless) (#648/#655/#1356).** Core discovery/order, editor/world texture overrides (including data-only `voxel/tiles` roughness/emissive), and pack theme overrides; a recorded GPU-rendered target-hardware visual pass remains external |
| 5 | Mod-manager UI | 1, 4 | Godot smoke + a11y | **Selection done.** Read-only list/detail, local enable/disable selection with requirements closure, profile-local single live-pack selection and world activation (#1364, `LIVE_PACK_SELECTION`), and bounded catalog/definition feeds; reorder and multi-pack live selection remain out of scope |
| 6 | Script sandbox implementation | Q-033 accepted (proposed D-044) | Unit + fault corpus | Untrusted script runs under a fuel budget with no filesystem/network; deterministic host calls; mismatched script hash rejected |

> [!note] Slice 2 fixture
> [[06 - Modding and Resource Packs#Copper Age demo pack|The Copper Age demo pack]] (`content/mods/copper-age/`) is the slice-2 fixture. It covers all six v1 document kinds (materials, props, rooms, recipes, buildings, tech), and every cross-document reference resolves inside the pack. Applying merged content to a live world remains open.

### Slice notes

- **Validator first.** The example pack and the UI both need one canonical "is this tree loadable?" answer. Keep the CLI library-only: no server, no save, no Godot.
- **Example pack is a test fixture, not content.** It belongs under a `content/` test tree and must not be installed by default. Its golden file pins the resolved order and error-free validation.
- **Compatibility and migration are blocked on review.** Do not implement D-036/D-037 fields until the ADRs are accepted; a rejected ADR is a valid outcome and leaves v1 fail-closed.
- **Resource packs are presentation-only.** They may replace textures, UI, and audio, but must not change voxels, stats, recipes, or the world checksum. Load order is explicit, not alphabetical-by-accident.
- **Sandbox is last and gated.** Q-033 is open; the proposed D-044 recommends WASM-only (wasmtime, no WASI, fuel metering, deterministic host ABI, server-side only). No script path ships before that decision is accepted.

## 4. Definition of done

| Roadmap exit criterion | Evidence |
|---|---|
| Copper Age pack adds a material, prop, recipe, building, and tech node | Slice 2 golden test plus validator output |
| A resource pack replaces textures and UI without affecting gameplay | Slice 4 smoke comparing the world checksum before/after and a rendered asset swap |
| A missing mod produces a readable placeholder and does not corrupt the save | Slice 4/5 fault tests: fail-closed load, placeholder name, unchanged save bytes |
| A server rejects a client with mismatched content and explains why | Existing D-034/D-035 mismatch path plus slice 3's compatibility codes, exercised over the wire |

## 5. Risks

| Risk | Mitigation |
|---|---|
| Two consumers (server registry vs pack loader) drift | One manifest grammar and error-code table; the server registry stays the runtime authority, the loader the on-disk validator |
| Namespace or version rules fork between D-006 and D-042 | Keep D-042/`content_registry` authoritative until D-006 is accepted; document the mapping in slice 3 |
| Resource packs accidentally change gameplay | Presentation-only allowlist and a checksum-equality test |
| Sandbox scope creep | Q-033/D-044 first; no script execution in v1 until accepted |
| Loader accepts a tree the world cannot run | Validator must use the same loader and registry provider as startup |

## 6. Deliberately not v1

- Steam Workshop or mod.io download/upload.
- Native (GDExtension or dynamic-library) mods.
- Multi-pack merging beyond one live pack; D-034's outer-v2 envelope stays single-pack.
- Automatic client download of server-required packs.
- Version ranges; pins are exact `id@version`.
- Client-side execution of untrusted scripts.

## 7. Next actions

1. Apply merged content documents to the live server registry (`--content-packs`) while keeping the base-only default and the save schema frozen.
2. Add build/recipe/tech consumption to the simulation behind a flag, then a migration fixture for D-036/D-037.
3. Keep the mod manager's local enable/disable selection in sync with any future server pack-selection contract; EN/DE once the surface is player-facing (the local single-player selection landed in Wave 78).
4. Apply resource-pack overrides to the world and blueprint scenes, with a missing-asset placeholder on every path.
5. Resolve Q-033 via D-044, then schedule the sandbox slice.

## 8. Mod manager panel (selection, 2026-12-12)

`godot/mod_manager.gd` + `godot/mod_manager.tscn` render one payload and own a local single-player selection. The panel does not discover packs, validate dependencies, or change order. Reuse the deterministic fixture and smoke in `godot/tests/mod_manager/`, `scripts/smoke_mod_manager.sh`, and `scripts/smoke_mod_selection.sh`.

**Payload contract.** The bridge `content_packs_json` read returns the same shape; the panel can also read it from `--mods-json PATH` (absolute, or a `res://` path resolved with `ProjectSettings.globalize_path`).

```json
{"format_version":1,
 "order":["copper:age","example:copper_age"],
 "packs":[{"id":"copper:age","version":"0.1.0","namespace":"copper",
           "requires":[],"provides":["copper:demo"],
           "path":"content/mods/copper-age"}],
 "errors":[]}
```

- `order` is authoritative. The rows render exactly that sequence; the panel never iterates `packs` for display order. A pack absent from `order` is hidden and reported as a structural error.
- A pack may carry `status` (`ok`/`error`) and `message`. Top-level `errors` entries and per-pack `status:error` messages are shown in the error section.
- `format_version` must be `1`. A malformed or unsupported payload prints `MOD_MANAGER status=failed` and exits non-zero in `--smoke`.

**Local selection rule.** Every row is a focusable enable/disable toggle; `S`/pad Y saves, `R`/pad X resets to all. The choice persists in `user://mods.cfg` as `[packs] enabled="id1,id2"`, trimmed, deduplicated, and written in discovered order. A missing file means all discovered packs are enabled. Unknown ids are ignored with a warning line and never crash. There are no reorder controls, and multiplayer remains server-authoritative for order and selection.

**World identity.** A D-034 saved world is compared with the active selection before it is opened. A disabled recorded pack refuses the open through the existing content-mismatch overlay with the missing/extra pack ids. Only pack ids are compared locally; the bridge still verifies checksums on a real load.

**Smoke contract.** `scripts/smoke_mod_manager.sh` runs the two-pack fixture twice plus the error and empty fixtures headless. Each marker must appear exactly once per run:

```text
MOD_MANAGER status=ok packs=2 order=copper:age,example:copper_age errors=0
MOD_MANAGER_A11Y status=ok checks=<n>
MOD_MANAGER_EMPTY status=ok
```

`scripts/smoke_mod_selection.sh` drives the same panel with an isolated cfg and prints `MOD_SELECTION status=ok checks=35 toggle=1 persist=1 apply=1 reset=1 mismatch=1 deny=1`. The error fixture prints `MOD_MANAGER status=ok packs=1 order=example:copper_age errors=1`. The two-pack runs also diff every `MOD_MANAGER*` line, proving the order, counts, focus model, and screen-reader labels are deterministic. No `!key!` fallback is allowed; the panel is English-only developer text until the shared localization slice covers it.

**Selection Copy / Export TSV.** The pack list has a focusable **Copy selection** / **Export selection TSV** pair in the ring after the load-error list (`search -> clear -> list -> copy -> export -> errors -> copy_selection -> export_selection -> reload -> live_pack -> live_apply -> live_cancel`). Both present every discovered pack in payload order, independent of the selected row, filter/search, and scroll: id, name, version, kind, enabled and selected (applied) state, state label, sorted requires/provides, path, status, related error lines, and the missing-from-packs flag. The header row, summary, `[Missing: ...]` reasons, button/status text, and a11y names are EN/DE under `base.ui.mod_selection.export.*`; a payload field the model does not carry (for example `kind`) renders `— [Missing: <reason>]` instead of a fabricated value, and empty lists render the localized `None`. Cells escape backslashes, tabs, CR, and LF (`\\`, `\t`, `\r`, `\n`) so the 13-column shape survives. Copy records the exact text through the headless-safe clipboard seam and reports an unavailable clipboard honestly. Export writes `user://exports/mod_selection.tsv` atomically (`.tmp` sibling plus rename) with injectable directory and 1,024-row / 1 MiB bounds, overwrites only on success, and refuses unavailable/empty/oversized/IO states without touching the final file. Both actions are read-only: they never change the selection, write `mods.cfg`, or read a pack directory. Marker: `MOD_SELECTION_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1` (`scripts/smoke_mod_selection_export.sh`).

**Feed status (2026-12-12).** The bridge `content_packs_json(dir)` read (#657) returns this payload in load order and is covered by `godot_ext` unit tests. The panel consumes the bridge by default and filters the returned `order` locally; `--mods-json` keeps its smoke hermetic.

**Localization deferral.** Mod-manager localization was attempted and reverted: the panel is a developer scene, D-022 applies to player-facing UI, and adding 73 unused EN/DE keys ahead of a player surface would leave dead strings. The panel chrome stays English-only until the selection surface becomes player-facing; the selection Copy/Export surface carries EN/DE keys under `base.ui.mod_selection.export.*` because the exported TSV is a user-facing artifact, and the Wave 105 live-pack section is a second exception with 52 EN/DE keys under `base.ui.mod_live_pack.*` for its user-facing selection/Apply/Cancel/a11y copy. See [[16 - Localization]].

## 9. Wave 49 reconciliation (2026-12-04)

| PR | Slice |
|---|---|
| #654 | Typed content documents + document merge |
| #655 | Godot resource texture-override preview |
| #656 | Read-only mod-manager panel |
| #657 | Bridge `content_packs_json` |
| #658 | Content-merge benchmark |
| #659 | Server `--check-content-packs` startup check |
| #660 | Recipe, building, and tech documents |
| #661 | `townsmith-content validate` |
| #662 | Bench fix for the new document kinds |

Merged at `9c85149`. The full gate and measured test total are recorded in [[00 - Start Here]]; benchmark numbers are in [[15 - Benchmarks]].

Done in wave 50: the Copper Age pack now ships a recipe, building, and tech node (#665); the mod manager reads the bridge feed by default with a source marker and fixture fallback (#666); and the 3D world scene applies resource overrides to road/building materials with a missing-asset placeholder (#667). Not done, with reasons: mod-manager enable/disable/reorder (needs a server selection contract); live document application (D-045 **accepted**; implementation starts with core runtime resolution and outer save v3, see [[93 - Live Content and Save Identity]]); EN/DE mod manager (developer-only surface, reverted); sandbox (D-044 Proposed).

**Later bridge wiring.** `content_packs_json` replaces the JSON file read and keeps the same `format_version`/`order`/`packs`/`errors` contract. The local single-player selection filters that order in GDScript (the bridge list API has no `enabled` parameter); reordering remains out of scope because the resolved order is the only order a client sees. Multiplayer selection stays server-owned.

## 10. Live content and save identity (proposed, 2026-12-04)

D-045 is **Accepted (2026-12-04)**. It defines one opt-in live pack per server world, a new outer save version 3 carrying `content { pack_id, pack_version, documents_checksum }`, and a fail-closed load matrix. The implementation contract, matrix, operator flags, and test plan are in [[93 - Live Content and Save Identity]]. Implementation order: core runtime resolution, server `--live-pack` startup, v3 envelope and load matrix, bridge mirror, mod-manager selection. Core resolution (#671), the v3 envelope and load matrix (#672), startup resolution (#673), the CLI resolve (#674), server placement pricing, bridge live content/pricing, and mod-manager selection (Wave 105) have landed; footprints, production, and simulation resolution remain. `--content-packs` without `--live-pack` remains a non-binding check. Adoption and switching are Q-130.

## 11. Wave 52 reconciliation (2026-12-04)

**Done this wave.** The live pack is now readable in both runtimes:

- `ServerWorld::content_definition` resolves `materials | props | rooms | recipes | buildings | tech` from the process-only `RuntimeContent`, reports `source: "live"`, returns the localization key as `name`, and never mutates or advances the tick (#678). Unknown kinds are `content.definition_kind`; the transport-only session rejects the command.
- Blueprint dependency resolution accepts the live pack's manifest id as a `mod` provider and appends it to the active id set for package validation (#678).
- The bridge mirrors the same read surface with `load_live_content`, `live_content_json`, `clear_live_content`, and `content_definition_json`; the slot is process configuration and survives world load/clear (#680). `content_definition_json(kind, id)` keeps `status`, `kind`, `id`, `found`, and `name`, and adds `source` (`"live"` when found), `pack_id`, `pack_version`, and a structured `definition` object for all six kinds. `definition` is the typed core definition serialized by the shared `RuntimeContent::definition_value` helper with deterministic sorted keys, retaining every authored field (materials: `category`, `density_kg_m3`, `color`, `cost_per_litre`, `tags`, `draft`; props: `footprint_m`, `height_m`, `cost`, `allowed_rooms`, `tags`, `draft`; rooms: `category`, `min_area_m2`, `required_tags`, `draft`; recipes: `inputs`, `outputs`, `seconds`; buildings: `footprint`, `stories`, `rooms`, `materials`; tech: `cost`, `requires`, `unlocks`). Missing IDs or no held pack return `found:false` with `name`, `source`, `pack_id`, `pack_version`, and `definition` all `null`; unknown kinds stay `content.definition_kind`; reads survive a poisoned lock and never mutate the slot. Server summaries and the bridge share `RuntimeContent::is_definition_kind` and `definition_name_key`, so kind and name resolution cannot drift.
- `crates/bench/src/bin/runtime_content.rs` measures 1,000 packs × 6 definitions: build median 4.6–5.4 ms, 5.1–6.8M lookups/s, canonical checksum pinned (#679).

**Bridge live pricing (Wave 104, 2026-12-25).** `world_blueprint_info`, `world_validate_placement`, `zone_growth_plan`, and `world_place_blueprint` now mirror the server's D-049 live-pack pricing: counted voxel materials map to `RuntimeContent::material_palette()` order and `core_city::pricing`, info/validation report additive `pricing_source` (and validation `material_cost`), placement charges/saves the derived cost, and unpriced/invalid live pricing refuses with `blueprint_package_invalid` before mutation or charging. Base-only worlds keep authored costs and byte-identical saves.

**Structured bridge content definitions (Wave 104, 2026-12-25).** `content_definition_json(kind, id)` now returns the full authored `definition` for all six kinds through shared core helpers (`RuntimeContent::definition_value`, `definition_name_key`, `is_definition_kind`) with `source`/`pack_id`/`pack_version` provenance, null fields for missing IDs and cleared/absent packs, deterministic sorted keys, poisoned-lock safety, and read-only behavior. Coverage: `cargo test -p godot_ext live_content`, `cargo test -p core_city runtime_content`, `cargo test -p townsmith-server content_definition`, and the twice-run headless smoke `scripts/smoke_content_definitions.sh` (`CONTENT_DEFINITIONS status=ok checks=869 kinds=6 fields=1 missing=1 bad_kind=1 empty=1 clear=1 readonly=1 batch=1 filter=1 page=1 bounds=1 deterministic=1`).

**Structured server content definitions over MP (Wave 105, 2026-12-25).** The authoritative `ServerMessage::ContentDefinition` reply now carries the same additive structured fields as the bridge: `kind`, `id`, `found`, `source`, `name`, `pack_id`, `pack_version`, and `definition`. Found ids resolve through the shared `RuntimeContent::definition_name_key`/`definition_value` helpers with the server's live-pack `ContentIdentity` as provenance; missing ids/no live pack return null for every optional field, unknown kinds stay `content.definition_kind`, and legacy summary payloads without the new fields decode with nulls. Reads stay Viewer-visible, read-only, and never advance the tick or change the world checksum. Coverage: `cargo test -p townsmith-server content_definition` (all six kinds equal core helper values, Viewer role, pack provenance, missing/no-pack null shapes, legacy protocol decode), the opt-in Godot path `--content-definition-script`/`--content-definition`, and the twice-run `scripts/smoke_mp_content_definition.sh` (`MP_CONTENT_DEFINITION status=ok queries=8 found=6 missing=1 bad_kind=1 fields=1 pack=copper:age pack_version=0.1.0 checksum=1b2a5b601a734d37`, ending `MP_CONTENT_DEFINITION_SMOKE status=ok runs=2 ... tick=6 world_checksum=6a238e448b0d0d76 commands=18`).

**Live-pack catalog discovery (Wave 105, 2026-12-25).** `content_live_packs_json(dir)` validates an absolute local mods root (no `..`, symlink escapes refused), discovers immediate pack directories in deterministic order, and validates each candidate through the same loader plus `merge_content_documents`/`RuntimeContent::build` path as `load_live_content` without touching the held `live_content` slot or any world/industry/content state. The payload has `status`, `format_version`, `count`, `valid`, `invalid`, `truncated`, `omitted`, sorted `entries` (`id`, `version`, `namespace`, bounded `path`, `status`, `valid`, total `definitions`, per-kind `counts`, `checksum`, and `code`/`message` for failures), and bounded `errors`; duplicate parsed IDs fail closed as `content.duplicate_id`, missing/empty roots keep their stable root/empty shapes, and results cap at 256 entries. Coverage: `cargo test -p godot_ext content_live_packs` (valid shipped packs, runtime checksum parity, invalid manifest/document entries, missing/empty/unsafe roots, duplicates, symlink escapes, cap, poisoned-lock/read-only) and the twice-run headless smoke `scripts/smoke_live_pack_catalog.sh` (`LIVE_PACK_CATALOG status=ok checks=79 packs=2 valid=2 invalid=0 parity=1 errors=1 empty=1 readonly=1 deterministic=1`), registered in the standalone UI smoke list.

**Content CLI definitions (Wave 105, 2026-12-25).** `townsmith-content definitions <dir>` prints deterministic structured definitions for all six kinds through the shared core helpers (`RuntimeContent::definition_value`/`definition_name_key`/`definition_counts`/`documents_checksum`, the same loader/merge/build path as `validate`/`resolve`). The positional `<dir>` is auto-detected as a base content directory (`content/base`, source `base`, null pack), a single pack directory (for example `content/mods/copper-age`, source `live`), or a mods root (`content/mods`, `examples/mod`); `--root DIR` and `--pack-dir DIR` force those forms. Filters are `--kind KIND` (the six plural `DEFINITION_KINDS` labels; unknown kinds fail with stable `content.definition_kind`, exit 2), `--id ID`, `--pack ID` (pack id or namespace, `base` for base content), and `--namespace NS`. `--json` emits one compact strict-JSON object with `status`, `packs`, `order`, `definitions`, `matched`, `returned`, `omitted`, `truncated`, `limit`, `checksum`, `kinds`, `filters`, and sorted `entries` (`kind`, `id`, `name`, `source`, `pack_id`, `pack_version`, `definition` matching the bridge/server fields); output is read-only and capped at 4,096 entries. Errors carry stable `content.*`/`docs.*` codes, exit 2, report on stderr, and emit one JSON error object on stdout in `--json` mode. Coverage: `cargo test -p townsmith-content --test definitions` (9 integration tests plus module unit tests) and the twice-run `scripts/smoke_content_cli_definitions.sh` (`CONTENT_CLI_DEFINITIONS status=ok checks=589 packs=3 definitions=22 entries=22 kinds=6 base=23 filters=10 errors=5 deterministic=1 checksum=blake3:e2afced390b0897c3a7279b019b1b5f95982efeeb9eb038e694a1115c36b5f27`), wired into the CI content job.

**Content CLI compare (Wave 106, 2026-12-26).** `townsmith-content compare <a> <b>` (also explicit `--a`/`--b`, `--a-root`/`--b-root`, `--a-pack-dir`/`--b-pack-dir`, `--a-base`/`--b-base`, `--json`, `--help`) loads both sources through the shared `content_loader` → `content_merge` → `RuntimeContent` pipeline, auto-detects base/pack/root per positional side, and compares canonical `(kind, id)` definitions in `DEFINITION_KINDS` order. Each side reports `source`, `packs`, `order`, `pack_identities`, `definitions`, `kinds`, and `checksum`; the diff reports exact `added`/`removed`/`changed`/`total_changes` totals, bounded listed entries (256) and nested authored-field `field_diffs` (32 per entry / 1,024 scanned, bounded strings/arrays/objects), with `--json` emitting one compact strict object and text using `CONTENT_COMPARE_*` lines. Invalid/usage inputs exit 2 with stable `content.*`/`docs.*`/`runtime.*`/`usage` codes; it is read-only and never touches a save/world or writes files. Coverage: `cargo test -p townsmith-content --test compare` plus the twice-run `scripts/smoke_content_cli_compare.sh` (`CONTENT_CLI_COMPARE status=ok checks=1595 identical=1 pack=1 base=1 added=2 removed=1 changed=3 fields=5 nested=1 bounded=1 errors=8 deterministic=1 readonly=1 checksum=blake3:e19727bb71e409a2fda51a5392d296c757e6bf8b82aab7bdb01e7e9e707f69d2`, CI content job; [[92 - Content Documents and Merge]], docs/100 E-69).

**Bounded bridge content definition listing (Wave 105, 2026-12-25).** `content_definitions_json(kind, namespace, after, limit)` lists definitions from the held `live_content` slot without activation or mutation, sharing `definition_entry_json` with `content_definition_json` so every entry has exact single-read parity (`status/kind/id/found/name/source/pack_id/pack_version/definition`). Empty `kind` selects all six kinds in canonical order; `namespace` matches the active pack id/namespace or a definition-id prefix; `after` is an exclusive `"<kind>:<id>"` cursor over deterministic `(kind, id)` order; `limit` 0 uses the default 50 and values above 200 clamp to 200 while negatives, unknown kinds, over-long/control filters, and malformed/unknown cursors return stable `content.definition_kind`/`content.definition_limit`/`content.definition_namespace`/`content.definition_cursor` error JSON. The strict bounded payload carries `format_version`, `kind`, `namespace`, `kinds`, pack identity/checksum, `total`, `count`, `limit`, `after`, `truncated`, `next_after`, and `entries`; no held pack returns `status:"ok"` with null pack fields and zero entries. Coverage: `cargo test -p godot_ext content_definitions`, `cargo test -p core_city runtime_content`, and the extended twice-run `scripts/smoke_content_definitions.sh` (`CONTENT_DEFINITIONS status=ok checks=869 kinds=6 fields=1 missing=1 bad_kind=1 empty=1 clear=1 readonly=1 batch=1 filter=1 page=1 bounds=1 deterministic=1`).

**World-scene live-pack opt-in (Wave 104, 2026-12-25).** The Godot world scene accepts `--live-pack-dir <abs> --live-pack-id <id>`, loads the pack before UI/ghost initialization, surfaces the active identity and live-derived placement cost/pricing tag in the HUD and placement preview, blocks placement with the full bridge refusal message on unpriced/invalid materials, charges the live cost through `world_place_blueprint`, and refreshes on runtime load/clear without stale prices. `scripts/smoke_world_live_pack.sh` is registered in the standalone UI registry and prints `WORLD_LIVE_PACK_SMOKE status=ok checks=<n> loaded=1 identity=1 ghost=1 ui=1 charge=1 forged=1 unpriced=1 cleared=1 revert=1 i18n=1 readonly=1 checksum=<16 hex>`.

**Live-pack placed-building roundtrip (Wave 105, 2026-12-25).** `townsmith-server --live-roundtrip-smoke` (`crates/server/src/live_roundtrip.rs`, `crates/server/tests/live_roundtrip.rs`, `scripts/smoke_live_pack_roundtrip.sh`) loads the committed `copper:age` pack, places a 1,000-litre blueprint priced at `300.0` from live `materials.json` (authored `1,000.0` ignored), checks the construction site total `300.0` / first Survey installment `9.0` and treasury debit, saves through the real atomic `.tmp`/rename path with outer v3 identity, reloads with the same live pack, and asserts a byte-identical resave plus placement record/view/placement checksum, construction site, treasury, content identity, and world checksum (`fb09e8522bada50d`). Strict load without the pack fails closed with `save.content_missing`; the explicit read-only inspection path retains the identity and refuses saves/mutations with `content_read_only` without changing bytes or state; another pack fails with `save.content_mismatch`; a base-only save fails with `save.content_identity_missing` and still round-trips on a base server. The CLI smoke runs twice and requires identical output: `LIVE_PACK_ROUNDTRIP status=ok pack=copper:age placed=1 cost=1 site=1 treasury=1 save=1 reload=1 placement=1 identity=1 missing=1 readonly=1 mismatch=1 base=1 checksum=fb09e8522bada50d content=blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0`.

**Mod-manager live-pack selection (Wave 105, 2026-12-25).** The mod manager appends a localized live-pack section listing `content_live_packs_json(dir)` entries (None/base + valid packs with id/version/namespace/counts; invalid packs disabled with their refusal reason), stages a selection and previews its effective identity/definitions or refusal, and applies/cancels. Apply saves `[live_pack]` (`pack_id`, `pack_dir`) atomically in the active profile's existing `settings.cfg` and activates the bridge `load_live_content`/`clear_live_content` slot; Cancel restores; None clears to base; invalid/missing selection attempts refuse without writing. The controls join the focus ring (`live_pack`, `live_apply`, `live_cancel`), mirror under RTL with LTR data, replay Dark/Light/High-contrast roles, and expose bounded EN/DE accessible labels. World startup applies the persisted selection before world/UI setup, lets `--live-pack-dir/--live-pack-id` override it without rewriting the profile, and fails clearly (`WORLD_LIVE_PACK_SELECTION status=error`) when the saved pack is missing/invalid; existing D-034/v2 fail-closed content-mismatch handling is unchanged and no world save schema changed. Evidence: `LIVE_PACK_SELECTION status=ok checks=120 catalog=1 invalid=1 persist=1 cancel=1 clear=1 reload=1 refuse=1 profile=1 theme=1 rtl=1 focus=1 i18n=1 readonly=1` and `WORLD_LIVE_PACK_SELECTION_SMOKE status=ok ... mode=persisted|cli|base ... strict=1 checksum=<16 hex>` twice-run (`scripts/smoke_live_pack_selection.sh`, registered; then-current `docs/16` floor 7638, now 7982; `docs/100` B-332; `docs/101`, `docs/102`).

**Still open.**

1. Placement material cost now uses live material `cost_per_litre` values on the authoritative server and in the Godot bridge (info/validation/zone-growth preview/placement; base-only worlds keep authored costs and byte-identical saves). Footprints, production, prop/room/building costs, and simulation still do not; the next behavioral slice needs a decision on which other base values a live definition may override.
2. Live-pack selection UI, profile-local persistence, world activation, EN/DE/a11y/gamepad/RTL wiring shipped in Wave 105 (`scripts/smoke_live_pack_selection.sh`; see above). Discovery/validation and bounded definition-list foundations also shipped via `content_live_packs_json` and `content_definitions_json`. Remaining: footprints, production, prop/room/building costs and simulation still do not consume live definitions; Q-130 adoption/rebinding (D-056 proposed) stays open; multi-pack live selection remains out of scope.
3. D-036 compatibility and D-037 migration fixtures stay Proposed; D-044 sandbox stays Proposed.

The live base layer is deliberately empty because built-in content is not expressed as documents; the runtime checksum covers the live pack only.

## Example mod (2026-12-09)

`examples/mod/tutorial_town/` ships one material, one room, and one prop with a
manifest, kept outside `content/mods` so the shipped pack order is unchanged.
`./scripts/check_example_mod.sh` copies the root to a temp directory, runs
`townsmith-content check`/`validate`, and asserts namespaced IDs and prop/room
references; it prints `MOD_EXAMPLE status=ok entries=3 pack=tutorial:town` and
runs in the CI content job. Default text mode keeps the original output: cargo
check output including `CONTENT_CHECK status=ok packs=1 ...`, then
`MOD_EXAMPLE status=ok entries=3 pack=tutorial:town` (validate succeeds through
`CONTENT_VALIDATE status=ok packs=1` in its captured log without printing it).
Failures keep their original nonzero exit behavior.

### Machine-readable mode (2026-12-21)

`./scripts/check_example_mod.sh --json` accepts no other arguments and writes
exactly one deterministic single-line JSON object on stdout; all cargo check,
validate, and Python validation chatter is captured to temporary files. Success
is:

```json
{"status":"ok","pack":"tutorial:town","entries":3,"packs":1}
```

Validation failures exit 1 and emit one stable failure object with no extra
fields (`status` is always `"failed"`):

- `{"status":"failed","reason":"content_check_failed"}` — cargo `check` failed
  or its log lacks `CONTENT_CHECK status=ok packs=1`.
- `{"status":"failed","reason":"content_validate_failed"}` — cargo `validate`
  failed or its log lacks `CONTENT_VALIDATE status=ok packs=1`.
- `{"status":"failed","reason":"invalid_manifest"}` — `mod.json` unreadable or
  not `tutorial:town`.
- `{"status":"failed","reason":"invalid_entries"}` — a `materials.json` entry
  is malformed, not `tutorial:*`, or lacks a `content.*` name key.
- `{"status":"failed","reason":"invalid_rooms"}` — a `rooms.json` entry is
  malformed, not `tutorial:*`, or lacks a `content.*` name key.
- `{"status":"failed","reason":"invalid_props"}` — a `props.json` entry is
  malformed/namespaced incorrectly or references a room outside the room set.
- `{"status":"failed","reason":"cargo_unavailable"}` — no `cargo` on `PATH`.
- `{"status":"failed","reason":"python_unavailable"}` — no `python3` on `PATH`.
- `{"status":"failed","reason":"example_mod_missing"}` — copying `examples/mod`
  failed.
- `{"status":"failed","reason":"validation_failed"}` — unexpected Python
  validation failure.

On JSON failures, stdout is only the JSON object and stderr carries bounded
diagnostics (at most 20 lines, each at most 240 characters; cargo logs keep at
most the last 19 lines truncated to 240 characters). Any unknown argument,
stray positional, duplicate `--json`, or `--json=VALUE` exits 2 with bounded
usage/error on stderr. When a JSON request is recognizable (any `--json` or
`--json=...` token), stdout carries
`{"status":"failed","reason":"invalid_arguments"}`; otherwise stdout stays
empty. No argument writes or downloads anything outside the temporary copy
under `TMPDIR`.

`./scripts/check_example_mod.sh --self-test` runs 24 isolated fixture cases
against a temporary copy of the script and a fake `cargo`, covering preserved
text success, text failure, JSON success, repeat determinism, strict argument
errors, and every failure reason. It prints
`MOD_EXAMPLE_SELF_TEST cases=24 status=ok` and never runs the real cargo
commands or network. The real-repo verification commands are:

```bash
bash scripts/check_example_mod.sh
bash scripts/check_example_mod.sh --json
bash scripts/check_example_mod.sh --self-test
```

## Sandbox validator v1 (2026-12-10)

`crates/core_city/src/mod_sandbox.rs` adds the deny-by-default contract for
future script mods without adding a runtime: a `sandbox.json` manifest (format
1, relative `.wasm` path, allowed exports, 1–1024 memory pages, 1–50M fuel,
empty host-import allow-list) and a header/section validator for the module
itself. It rejects path escapes, symlinks, oversized modules (8 MiB), bad magic,
unexpected sections, imports, and unknown exports with stable `sandbox.*` codes.
No code is executed or downloaded in v1.

`./scripts/check_mod_sandbox.sh` prints `MOD_SANDBOX status=ok checks=19
imports=0` (after `MOD_SANDBOX_RUNTIME runtime=none execution=disabled`) and
fails if a WASM runtime dependency appears in `Cargo.lock`. Default text mode
keeps the existing failure markers on stderr and exit code 1:
`MOD_SANDBOX status=failed checks=<n> reason=too_few_tests`,
`MOD_SANDBOX status=failed reason=import_allowlist_not_empty`, and
`MOD_SANDBOX status=failed reason=wasm_runtime_dependency`; a failing cargo
invocation keeps cargo's nonzero exit code and output.

### Machine-readable mode (2026-12-21)

`./scripts/check_mod_sandbox.sh --json` accepts no other arguments and writes
exactly one deterministic single-line JSON object on stdout; cargo/test chatter
is captured to a temporary log instead. Success is:

```json
{"status":"ok","checks":19,"imports":0,"runtime":"none","execution":"disabled"}
```

Check failures exit 1 and emit one of these bounded objects (no cargo output on
stdout; `cargo_test_failed` may print at most 20 log lines truncated to 240
characters each on stderr):

- `{"status":"failed","reason":"too_few_tests","checks":<n>}`
- `{"status":"failed","reason":"import_allowlist_not_empty","checks":<n>}`
- `{"status":"failed","reason":"wasm_runtime_dependency","checks":<n>}`
- `{"status":"failed","reason":"cargo_test_failed"}` (no `checks` key because the
  test count is unknown)

Any unknown argument, stray positional, duplicate `--json`, or `--json=VALUE`
exits 2 with a bounded usage/error on stderr. When a JSON request is
recognizable (any `--json` or `--json=...` token), stdout also carries
`{"status":"failed","reason":"invalid_arguments"}`; otherwise stdout stays
empty. No argument writes or downloads anything outside the temporary log.

`./scripts/check_mod_sandbox.sh --self-test` runs 18 fixture cases against a
temporary copy of the script and a fake `cargo`, covering argument parsing,
text/JSON success, repeat determinism, all failure reasons, and bounded error
output; it prints `MOD_SANDBOX_SELF_TEST cases=18 status=ok` and never runs the
real cargo suite. The real-repo verification commands are:

```bash
bash scripts/check_mod_sandbox.sh
bash scripts/check_mod_sandbox.sh --json
bash scripts/check_mod_sandbox.sh --self-test
```
