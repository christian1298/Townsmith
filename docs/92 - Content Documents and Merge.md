---
title: Content Documents and Merge
project: Townsmith
status: active
updated: 2026-12-26
tags:
  - townsmith
  - modding
  - content
  - core
---

# 92 — Content Documents and Merge

> [!abstract] What this note is
> The v1 typed content-document contract and its deterministic core merge. It covers `materials.json`, `props.json`, and `rooms.json` only. It does not define recipes, buildings, or tech trees, does not apply a merged pack to a live world, and does not replace [[06 - Modding and Resource Packs]], [[84 - Content Registry Modes]], or [[91 - Phase 7 Modding Plan]].

## 1. Documents

Each pack directory may contain three canonical files. A missing file or directory is an empty document, so a pack can ship only the kinds it adds.

| File | Collection key | Definition |
|---|---|---|
| `materials.json` | `materials` | `MaterialDef` |
| `props.json` | `props` | `PropDef` |
| `rooms.json` | `rooms` | `RoomDef` |

Every document is:

```json
{
  "format_version": 1,
  "materials": [
    {
      "id": "example:copper_sheet",
      "name_key": "content.material.copper_sheet",
      "category": "metal",
      "density_kg_m3": 8960,
      "color": [0.72, 0.42, 0.24],
      "cost_per_litre": 0.3,
      "tags": ["finish", "conductive"],
      "draft": true
    }
  ]
}
```

### Recipe, building, and tech documents

| File | Collection key | Entry |
|---|---|---|
| `recipes.json` | `recipes` | `{id, name_key, inputs, outputs, seconds}` |
| `buildings.json` | `buildings` | `{id, name_key, footprint, stories, rooms, materials}` |
| `tech.json` | `tech` | `{id, name_key, cost, requires, unlocks}` |

- `MaterialQuantity` is `{material: <material id>, quantity: 1..=1_000_000}`.
- Recipes need at least one output; `seconds` is `1..=86_400`.
- Buildings have `footprint: [width, depth]` each `1..=128`, `stories: 1..=64`, `rooms: [<room id>]`, and bounded material quantities.
- Tech `cost` is `<= 100_000_000`; `requires` and `unlocks` reject duplicates within the list.
- `name_key` is non-empty and at most 96 bytes; unknown fields and out-of-range values are `docs.invalid_json`.

`ContentDocuments::validate_references` checks references **inside the supplied document set only** (bundled base content is not consulted): recipe materials, building rooms and materials, prop `allowed_rooms`, tech `unlocks` buildings, and tech `requires` techs. Codes are `docs.unknown_material`, `docs.unknown_room`, `docs.unknown_building`, and `docs.unknown_tech`; the first error is deterministic by document kind, entry ID, then field order. `townsmith-content validate` and the server `--check-content-packs`/`--content-packs` gate call the same pass.

The material, prop, and room element schemas are the existing registry definitions, not copies: `content_docs` calls the same `validate_material` / `validate_prop` / `validate_room` code, so ID grammar, numeric ranges, tag rules, and required fields stay identical to [[84 - Content Registry Modes]].

## 2. Parsing

`ContentDocuments::from_pack_dir(path)` reads the three files with a size-capped reader and validates each one. `ContentDocuments::from_json_strs` parses in-memory input for tests and tools.

Limits:

- 4 MiB per file (`MAX_CONTENT_DOC_BYTES`).
- 4,096 entries per document (`MAX_CONTENT_DOC_ENTRIES`).
- `format_version` must be 1.

Codes:

| Code | Meaning |
|---|---|
| `docs.io` | The file or directory could not be read. |
| `docs.invalid_json` | Malformed JSON, non-UTF-8, unknown field, or a schema violation. |
| `docs.unsupported_version` | `format_version` is not 1. |
| `docs.duplicate_id` | The same ID appears twice in one document. |
| `docs.invalid_id` | The ID is not a valid namespaced content ID. |
| `docs.too_large` | The file exceeds 4 MiB. |
| `docs.too_many_entries` | The document has more than 4,096 entries. |

Duplicate detection is per document. The same ID may appear in different kinds (for example a material and a prop); cross-kind claims are left to registry validation and to the merge. Unknown fields are rejected so a typo cannot silently become a no-op.

## 3. Merge

`merge_content_documents(packs)` resolves the pack load order with the existing loader (Kahn ordering, stable ID ties), reads every pack's documents, and merges entries keyed by `(kind, id)` where kind is `material`, `prop`, or `room`.

- Identical duplicates are accepted. "Identical" means the validated definition is structurally equal.
- Any difference fails closed with `content.merge_conflict`, naming the kind, the ID, and the first and second pack.
- There is no override syntax and no last-wins rule.
- Output is sorted by kind (material, prop, room) then ID, independent of input order.
- `MergedDocuments` exposes `entries`, `order`, `sources` (`"<kind>:<id>"` → pack id), `len`, `material`/`prop`/`room` lookups, and per-kind iterators.
- A document error inside a pack is propagated as `MergeError::Documents`; `code()` returns the underlying `docs.*` code.

The merge is data-structure only. The live server and bridge consume the merged documents for content-definition reads, dependency resolution, and placement material pricing ([[17 - Materials and Structure]] §9.2); footprints, other building costs, production, and simulation still use base or authored values. The Godot world scene's opt-in `--live-pack-dir/--live-pack-id` path uses those merged `materials.json` prices for the placement preview/ghost, refusal surface, and placement charge; the active live-pack identity and live price tag are localized EN/DE (`WORLD_LIVE_PACK_SMOKE`, `scripts/smoke_world_live_pack.sh`).

### Structured definition reads

`RuntimeContent` exposes one schema for reads through `DEFINITION_KINDS`, `is_definition_kind`, `definition_name_key(kind, id)`, and `definition_value(kind, id)` using the plural kind labels `materials`, `props`, `rooms`, `recipes`, `buildings`, and `tech`. `definition_value` serializes the validated core definition with `serde_json` in deterministic sorted-key order, preserving every authored field:

| Kind | Structured `definition` fields |
|---|---|
| `materials` | `id`, `name_key`, `category`, `density_kg_m3`, `color`, `cost_per_litre`, `tags`, `draft` |
| `props` | `id`, `name_key`, `footprint_m`, `height_m`, `cost`, `allowed_rooms`, `tags`, `draft` |
| `rooms` | `id`, `name_key`, `category`, `min_area_m2`, `required_tags`, `draft` |
| `recipes` | `id`, `name_key`, `inputs`, `outputs`, `seconds` |
| `buildings` | `id`, `name_key`, `footprint`, `stories`, `rooms`, `materials` |
| `tech` | `id`, `name_key`, `cost`, `requires`, `unlocks` |

Both runtimes return the structured read: the authoritative server's `content_definition` reply carries `kind`, `id`, `found`, `source`, `name`, `pack_id`, `pack_version`, and `definition` (#1362; legacy summary payloads decode with the optional fields null), and the bridge's `content_definition_json(kind, id)` carries the same summary/provenance plus `definition` with a top-level `status`. The bridge batch `content_definitions_json(kind, namespace, after, limit)` returns exact single-read parity entries across all six kinds in canonical `(kind, id)` order with pack-id/namespace or id-prefix filtering, an exclusive `<kind>:<id>` cursor, default 50/max 200 limits, stable `content.definition_*` errors, and a null/zero shape when no pack is held (#1363). Missing IDs and cleared/absent live packs return `found:false` with `name`, `source`, `pack_id`, `pack_version`, and `definition` all `null`; an unknown kind is `content.definition_kind`. Reads never mutate the pack slot, world, or checksum and survive a poisoned lock.

The bridge headless smoke `scripts/smoke_content_definitions.sh` exercises all six kinds, missing IDs, unknown kinds, empty/cleared state, batch filters/paging/limits, determinism, and read-only identity twice (`CONTENT_DEFINITIONS status=ok checks=869 kinds=6 fields=1 missing=1 bad_kind=1 empty=1 clear=1 readonly=1 batch=1 filter=1 page=1 bounds=1 deterministic=1`); `scripts/smoke_mp_content_definition.sh` covers the authoritative server/MP client path (`MP_CONTENT_DEFINITION`), and Rust tests cover the shared core helpers and server/bridge parity.

### Content CLI definitions (Wave 105)

`townsmith-content definitions <dir> [--kind KIND] [--id ID] [--pack ID] [--namespace NS] [--json]` (also `--root DIR` / `--pack-dir DIR` / `--help`) is the offline authoring counterpart to the bridge read. It never parses documents itself: it discovers/loads packs with `content_loader`, merges with `content_merge`, builds `RuntimeContent` over the shared base/live validation path, and formats `definition_value`, `definition_name_key`, `definition_counts`, and `documents_checksum`. The positional directory is auto-detected as a base content directory (`content/base`: source `"base"`, null `pack_id`/`pack_version`), a single pack directory (`content/mods/copper-age`: source `"live"`), or a mods root (`content/mods`, `examples/mod`); `--root` forces root discovery and `--pack-dir` forces one pack directory. `--kind` accepts only the six plural `DEFINITION_KINDS` labels and rejects anything else with `content.definition_kind` and exit 2; `--id` is an exact namespaced ID; `--pack` matches either the defining pack ID or ID namespace (`base` matches base content); `--namespace` filters by the ID prefix.

Entries sort by kind (`DEFINITION_KINDS` order) then ID and carry the bridge detail fields `kind`, `id`, `name` (localization key), `source`, `pack_id`, `pack_version`, and `definition`. `--json` emits one compact strict-JSON object with `status`, `packs`, `order`, `definitions` (loaded total), `matched`, `returned`, `omitted`, `truncated`, `limit` (4,096), `checksum`, `kinds`, `filters`, and `entries`; the checksum matches `resolve`/`validate` for the same source. Text mode prints one `DEFINITION ... definition=<json>` line per entry and a `CONTENT_DEFINITIONS status=ok ...` summary. The command is read-only, creates no files, and caps emitted entries deterministically; failures exit 2 with stable `content.*`/`docs.*` codes reported on stderr and, under `--json`, exactly one JSON error object on stdout. Integration coverage is `crates/content_cli/tests/definitions.rs` (shared-runtime parity, base provenance, direct pack and all six kind filters, id found/missing, pack/namespace filters, strict args/errors, determinism/read-only, 4,096-entry truncation) plus module unit tests; the twice-run smoke is `scripts/smoke_content_cli_definitions.sh` (`CONTENT_CLI_DEFINITIONS status=ok checks=589 packs=3 definitions=22 entries=22 kinds=6 base=23 filters=10 errors=5 deterministic=1 checksum=blake3:e2afced390b0897c3a7279b019b1b5f95982efeeb9eb038e694a1115c36b5f27`), invoked by the CI content job.

### Content CLI compare (Wave 106)

`townsmith-content compare <a> <b> [--json]` (also `--a DIR`/`--b DIR`, `--a-root DIR`/`--b-root DIR`, `--a-pack-dir DIR`/`--b-pack-dir DIR`, `--a-base DIR`/`--b-base DIR`, and `--help`) is the read-only offline comparison counterpart to `definitions`. Both sources load through the shared `content_loader` → `content_merge` → `RuntimeContent` pipeline in `crates/content_cli/src/definitions.rs`; each positional path auto-detects a base content directory (`source: "base"`), a single pack directory (`source: "pack"`), or a mods root (`source: "root"`), while the explicit per-side flags force that interpretation. Positional paths fill unset sides in order, and one side may use a flag while the other uses a positional path. Missing, duplicate, conflicting, or unknown arguments fail with exit 2 and `CONTENT_CLI status=error code=usage` on stderr; the command never parses documents itself, touches a save/world, or writes to disk.

The resolved definitions on each side are compared canonically by `(kind, id)` in `DEFINITION_KINDS` order then ID order. Each side reports `source` (`base`/`pack`/`root`), `packs`, load `order`, `pack_identities` (`{id, version, namespace}` in load order), `definitions`, `kinds` counts, and the shared canonical `blake3:<64 hex>` `checksum`. `--json` emits exactly one compact strict-JSON object with `status`, `a`, `b`, `identical`, `added`/`removed`/`changed` totals, `total_changes`, `listed`, `omitted`, `truncated`, `limit` (256), `field_diffs`, `field_diffs_listed`, `field_diffs_truncated`, `field_diffs_limit_per_entry` (32), and `entries` sorted by canonical `(kind, id)`:

- `added` entries carry `kind`, `id`, `change`, `pack_id`, `pack_version`, `name`, and the bounded `definition` from the B side.
- `removed` entries carry the same fields with the bounded `definition` from the A side.
- `changed` entries carry `kind`, `id`, `change`, both `a`/`b` metadata (`pack_id`, `pack_version`, `name`), and deterministic `field_diffs` (`path`, `operation` ∈ `added`/`removed`/`changed`, `before`, `after`) with nested object key paths and array index paths (for example `inputs[0].quantity`, `materials[0].quantity`, `tags[2]`); array length differences compare the common prefix then report trailing indices as added/removed.

Bounds are explicit and deterministic: at most 256 added/removed/changed entries are listed (category counts and `total_changes` stay exact, with `omitted`/`truncated`), each listed changed definition lists at most 32 field diffs and scans up to 1,024 differences (`field_diffs_total` and `field_diffs_truncated`), and authored strings/arrays/objects are capped at 160 characters, 32 items, and 32 fields plus omission markers (depth 8; paths 256 characters; diagnostics 512 characters). Success output never includes filesystem paths. Text mode prints `CONTENT_COMPARE_SIDE`, `CONTENT_COMPARE_IDENTITY`, `CONTENT_COMPARE_ADDED`/`REMOVED`/`CHANGED`, `CONTENT_COMPARE_FIELD`, optional `CONTENT_COMPARE_TRUNCATED`, and a `CONTENT_COMPARE status=ok ...` summary, with control characters escaped so an authored value cannot split a line. Failures exit 2 with stable `content.*`/`docs.*`/`runtime.*`/`usage` codes, `CONTENT_COMPARE status=error code=... message=...` on stderr, and (under `--json`) one strict JSON error object on stdout.

Unit tests live in `crates/content_cli/src/compare.rs` and integration coverage in `crates/content_cli/tests/compare.rs` (identical sources and explicit flags, shared-runtime checksums/identities, added/removed/changed nested diffs, reverse comparison, usage/source/error codes, bounds/escaping, read-only and no success path leaks). The twice-run smoke `scripts/smoke_content_cli_compare.sh` is registered in the CI content job and ends with `CONTENT_CLI_COMPARE status=ok checks=1595 identical=1 pack=1 base=1 added=2 removed=1 changed=3 fields=5 nested=1 bounded=1 errors=8 deterministic=1 readonly=1 checksum=blake3:e19727bb71e409a2fda51a5392d296c757e6bf8b82aab7bdb01e7e9e707f69d2` and `CONTENT_CLI_COMPARE_SMOKE OK`; manual/tooling verification is [[100 - Manual Test Checklist]] E-69.

### Live-pack catalog discovery

The read-only bridge `content_live_packs_json(dir)` discovers immediate pack directories under an absolute mods root and validates each candidate through the same loader → `merge_content_documents` → `RuntimeContent::build` path as `load_live_content`/`resolve_live_content`, without activating any pack or touching the held `live_content` slot. Each entry reports `id`, `version`, `namespace`, bounded `path`, `status`/`valid`, total `definitions` plus per-kind `counts`, canonical `blake3:` `checksum`, and per-entry `code`/`message` for invalid manifests or content (for example `content.invalid_manifest`, `content.manifest_missing`, `content.path_escape`, `content.duplicate_id`, `docs.invalid_json`). Entries sort by pack ID then path (unknown-ID errors after known IDs), duplicates fail closed, and the response caps at 256 entries with `truncated`/`omitted`. Valid entries match `load_live_content`'s definitions and checksum exactly; root failures return `invalid_content_path`, `content.directory_missing`, `content.not_a_directory`, or `content.io`. Rust coverage is `cargo test -p godot_ext content_live_packs`; the twice-run bridge smoke is `scripts/smoke_live_pack_catalog.sh` (`LIVE_PACK_CATALOG status=ok checks=79 packs=2 valid=2 invalid=0 parity=1 errors=1 empty=1 readonly=1 deterministic=1`).

### Live-pack selection UI (Wave 105)

The mod manager's appended **Live pack (single-player)** section consumes the read-only catalog and offers None (base) or exactly one valid live pack; invalid entries stay disabled with their refusal code/message. Apply persists `[live_pack]` (`pack_id`, `pack_dir`) atomically into the active profile's existing `settings.cfg` and calls the bridge `load_live_content`/`clear_live_content` slot; Cancel restores the persisted choice; None clears to base. World startup applies that persisted choice before UI/save setup, with `--live-pack-dir/--live-pack-id` taking precedence and a missing/invalid persisted pack failing clearly as `WORLD_LIVE_PACK_SELECTION status=error` without touching saves. The document-layer live slot remains process-only; save identity (outer v3 / bridge D-034 v2) is unchanged. Twice-run contract: `LIVE_PACK_SELECTION` and `WORLD_LIVE_PACK_SELECTION_SMOKE` (`scripts/smoke_live_pack_selection.sh`, registered; docs/91 §10, docs/93, docs/102).

## 4. Tests

`crates/core_city/src/content_docs.rs` covers the real example and Copper Age packs, missing files, partial packs, malformed JSON, unknown fields, negative numbers, non-UTF-8, versions 0 and 2, duplicate IDs, cross-kind IDs, malformed ID forms, the 4 MiB and 4,096-entry bounds, and directory errors.

`crates/core_city/src/content_merge.rs` covers disjoint merges, identical duplicates, conflicting definitions (including the new building kind), determinism, document-error propagation, and the real two-pack merge (19 definitions: 6 materials, 6 props, 4 rooms, 1 recipe, 1 building, 1 tech node). `runtime_content::tests::definition_read_helpers_cover_all_six_kinds` covers the shared structured read helpers, and `godot_ext` / `townsmith-server` tests cover the bridge's six-kind structured responses and server parity against the same core helpers. `crates/content_cli/tests/definitions.rs` and the `definitions` module unit tests cover the CLI definitions contract; `crates/content_cli/tests/compare.rs` and the `compare` module unit tests cover the read-only content comparison contract; `scripts/smoke_content_cli_definitions.sh` runs the CLI twice on the base and a three-pack fixture with error and filter checks, and `scripts/smoke_content_cli_compare.sh` runs the CLI twice across identical base/pack/root sources, a fixture with added/removed/changed nested diffs, bounded-string/array/count fixtures, and error paths.

## 5. Non-goals

- Full live consumption of definitions by footprints, production, simulation, and non-placement costs.
- Replacing the base registry or multi-pack live merge.
- Migration or `D-036`/`D-037` compatibility paths (planned in §6; not implemented); live save identity is documented in [[93 - Live Content and Save Identity]].
- A mod-manager reorder control or multi-pack live selection; the profile-local single live-pack selection landed in Wave 105 (#1364, `docs/91` §10).

Those are later Phase 7 slices; see [[91 - Phase 7 Modding Plan]].

## 6. Content-ID migration plan (D-036/D-037, proposed)

> [!warning] Plan only, not implemented
> [[10 - Decisions]] D-036 (pack compatibility) and D-037 (content-ID migrations) are **Proposed** and unimplemented. Nothing in this section ships: there is no compatibility list, migration table, source-version field, migration command, or committed fixture in the tree, and this section does not accept either ADR. It turns the two ADRs into an implementation and test plan; Q-116 and Q-118 stay open in [[09 - Open Questions]].

### 6.1 Surfaces and vocabulary

Three consumers read a saved content identity today, and they do not share one envelope:

| Consumer | Save envelope | Recorded identity | Stable refusal family |
|---|---|---|---|
| Godot bridge (D-034) | outer v2 | `content { format_version: 1, pack_id, pack_checksum, registry_checksum }` (FNV-1a) | `content_pack_missing`, `content_pack_mismatch`, `content_pack_checksum_mismatch`, `content_registry_checksum_mismatch`, `content_multiple_packs_unsupported` |
| Authoritative server (D-045) | outer v3 | `content { pack_id, pack_version, documents_checksum }` (BLAKE3) | `save.content_missing`, `save.content_mismatch`, `save.content_identity_missing`, `save.invalid_content_identity` |
| `townsmith-content save inspect` | any | read-only comparison | `save.content_mismatch`, `save.content_missing`, `save.invalid_content_identity`, `content.duplicate_id`, `content.ambiguous_manifest` |

- A **content ID** is the namespaced key `(kind, id)` stored in a world record or `.tsbp` metadata, for example `example:copper_roof` as a material.
- A **migration** is an exact per-format `from -> to` map for one `content_version` step (D-037). It is data, never a prefix, glob, regex, version range, or display-name match.
- A **compatibility acceptance** is a D-036 opt-in that lets a save load when the active pack declares its exact prior pack/registry checksum pair. It never remaps an ID.
- `content_version` (D-037 integer, starting at 1) is not `pack_version` (the D-045 semver string) and not the manifest `version` (the semver-like pack release string). The relationship between the three is undecided (§6.5).

D-036/D-037 are written against the D-034 FNV-1a identity. The v3 BLAKE3 `documents_checksum` is a later envelope (D-045), and neither ADR says how a migration recomputes it.

### 6.2 Migration matrix

"Today" is shipped behavior. "Under D-036/D-037" is what the proposed ADRs require. *No code defined* means an open question (§6.5), not permission to invent one.

| Scenario | Today | Under D-036/D-037 (proposed) | Preserved / rejected | Stable code |
|---|---|---|---|---|
| **Pack rename** (manifest id `old` → `new`) | The identity gate compares `pack_id` first. Bridge: `content_pack_mismatch`; mod selection reports `content_pack_missing` when the recorded pack is disabled. Server v3: `save.content_mismatch`. | D-036 refuses: rule 1 requires the same `pack_id` and forbids renaming or replacing a pack. D-037 cannot express it: maps are per pack and own-namespace only, and cross-pack moves need a game-owned migration. The proposed D-056 offline rebind (Q-130) changes only the saved identity; it does not remap IDs. | Preserved: the old save and packages until an explicit action. Rejected: a load under the old identity; a pack-authored map into the new namespace. | `content_pack_mismatch`, `content_pack_missing`, `save.content_mismatch`; no D-036/D-037 code |
| **Pack split/merge** | One D-034 pack per save. Bridge: more than one active pack is `content_multiple_packs_unsupported`; an extra required pack is `content_pack_mismatch`; a disabled or replaced recorded pack is `content_pack_missing`. Server v3: `save.content_mismatch`. | Out of scope for both. D-036 is one pack and excludes replacement; D-037 is one pack at a time and excludes multi-pack and cross-pack moves. A split or merge needs a new ADR, and Q-127 if it changes the multi-pack policy. | Preserved: the old save. Rejected: multi-pack identity; split/merge migration. | As today |
| **Content ID rename** (same pack and namespace) | The rename changes definitions, so the identity gate fails first: `content_pack_checksum_mismatch` (and `content_registry_checksum_mismatch` once the pack checksum matches) in the bridge; `save.content_mismatch` in server v3. In D-035 read-only the old ID stays opaque. With no identity (base-only save) the old ID resolves to nothing; document validation reports `docs.unknown_*`. | D-036 may accept the prior exact pair with an opt-in (`compatible`), but never remaps. D-037: a normal load reports `content_migration_required` when a declared step maps the ID, `content_migration_missing` when no step maps it or the target is absent, and `content_migration_version_unknown` when the source version cannot be established. An explicit rewrite applies the map; re-running is `not_needed`. | Preserved: record fields and meaning when the target has the same kind; the old save, `.bak`, and `.tsbp` packages until commit. Rejected: implicit remap on load; substitution or nearest match; partial write. | Today: `content_pack_checksum_mismatch`, `content_registry_checksum_mismatch`, `save.content_mismatch`. Proposed: `content_migration_required`, `content_migration_missing`, `content_migration_version_unknown` |
| **Content ID removal** | Same identity gate as a rename. Read-only keeps the ID opaque; a normal load never drops the record, it simply has no definition. | No tombstone and no `null` target. The load fails with `content_migration_missing` naming the kind and ID; the player must repair or remove the affected building or package explicitly. A blueprint using removed content is reported and left untouched. | Preserved: the record, old save/package, and `.bak`. Rejected: silent deletion or a map that drops a record. | Proposed: `content_migration_missing`. Today: the identity codes, then a kind lookup that finds nothing |
| **Kind change** (the same ID moves from one kind to another) | Documents and merge are keyed by `(kind, id)`, so a material and a prop with the same ID may coexist. Registry-manifest cross-kind rules apply to mod/pack IDs, not content IDs. A reference to the old kind resolves to nothing; no code says "kind changed". | Maps are per format and a target must exist with the same kind. A `materials` map to an ID that is only a prop fails `content_migration_missing`. D-037 cannot move a record between kinds; it is a removal from the old kind plus a new definition in the new one, so the old record needs repair or removal. | Preserved: the new kind's definition; the old record until repaired. Rejected: a cross-kind target; implicit reinterpretation. | Proposed: `content_migration_missing`. Today: no dedicated code |
| **Namespace change** (ID moves to another pack or `base`) | A pack may define IDs only in its own namespace: `content_namespace` (bridge, from `PackError::Namespace`); `base` is `content_reserved_namespace`. A manifest-ID change is `content_pack_mismatch`. A duplicate claim with another pack is `content.merge_conflict` (documents) or `content.invalid_registry` / `content.kind_mismatch` (registry manifest). | A pack migration may map only its own namespace to its own namespace. Moving to `base` or another pack needs a base or registry migration owned by the game. A pack-authored map with an outside target is refused, but D-037 names no code for that refusal. If a game-owned base migration moves the ID, the rename row applies. | Preserved: the old namespace's content until a game-owned migration. Rejected: pack-authored cross-namespace maps. | Today: `content_namespace`, `content_reserved_namespace`, `content_pack_mismatch`, `content.merge_conflict`, `content.invalid_registry`, `content.kind_mismatch`. Proposed: no code defined |
| **Duplicate / ambiguous claim** | One document: `docs.duplicate_id`. Same `(kind, id)` with different definitions across packs: `content.merge_conflict` (identical duplicates are accepted). Registry manifest: `content.invalid_registry` (same kind) or `content.kind_mismatch` (cross-kind). Live pack reusing a base ID: `runtime.base_override`; one source twice: `runtime.duplicate_definition`. `save inspect`: reasons `ambiguous_pack` (`content.duplicate_id`) and `ambiguous_manifest` (`content.ambiguous_manifest`). Pack/base collision: `content_duplicate_id`. | D-036 changes nothing here: it accepts an identity, not definitions. D-037 requires a validated map; a target that is absent or ambiguous must refuse the plan before writing. D-037 defines no code for a target collision or for two sources mapping to one target. After a rewrite the existing merge/runtime codes still apply, and the plan must be all-or-nothing. | Preserved: the old save and package on refusal. Rejected: an ambiguous or colliding map; a partial rewrite. | As today; proposed: no new code defined |

A **definition-only change** with no ID move (a cost or texture-path fix) is the Q-116 case: D-036 may accept the prior pair and an explicit D-037 migration reports `not_needed`. It is not a row because no content ID changes.

### 6.3 Save-identity rules

| Recorded vs active | Today | Under D-036/D-037 (proposed) | What is written |
|---|---|---|---|
| Exact `pack_id` + `pack_checksum` + `registry_checksum` | Load. A later save writes the same recorded identity (D-034). | Unchanged. An explicit migration reports `not_needed`. | Nothing on load; a save writes the recorded identity. |
| Same `pack_id`, different `pack_checksum` | `content_pack_checksum_mismatch` (bridge); `save.content_mismatch` (server v3). | Default unchanged. With the exact prior pair declared and the explicit opt-in (`world_load_content_compatible(path, expected_seed, true)` / `--accept-compatible-pack`), the load proceeds with `content_identity_status = compatible` and records the accepted prior checksums and `content_version`. D-036 still remaps no ID. A later save writes the current identity (D-036 refines D-034 for this case only). | Load: nothing. Later save: the current identity. |
| Same `pack_id` and `pack_checksum`, different `registry_checksum` | `content_registry_checksum_mismatch`. | Accepted only when the exact pair is listed. Otherwise unchanged. | As above. |
| Different `pack_id` | `content_pack_mismatch`; server v3 `save.content_mismatch`. | Unchanged; D-036 does not rename a pack. | None. The proposed D-056 rebind is the identity-only path. |
| Pack missing | Strict: `content_pack_missing` (bridge) or `save.content_missing` (server). D-035 read-only (`world_load_content_checked(..., true)` / `--accept-missing-content`) keeps the recorded identity, leaves IDs opaque, and refuses saves with `content_read_only`. | Unchanged. A missing pack is not a D-036 acceptance (rule 4), and read-only mode cannot migrate: a migration needs the target pack and a known source version. | None in read-only; every save returns `content_read_only`. |
| More than one active pack | Bridge: `content_multiple_packs_unsupported`. Server v3 selects one live pack. | Unchanged; both ADRs are single-pack. | None. |

**What a migrated save writes** (D-037):

- Every mapped ID in each covered format, and nothing else: no substitute for an unmapped ID, no deletion for a removal.
- The target identity: target `pack_id`, current pack and registry checksums (D-034) or current `pack_version` and recomputed `documents_checksum` (D-045). A pack save does not record `content_version` today: D-037 resolves the source version through D-036's prior entry, and a base-only save needs the schema field that D-037 marks as a prerequisite.
- In the result summary, not the save body: source and target `content_version`, the accepted prior pack checksum, per-format mapped/unchanged/unmapped counts, the new save checksum, the retained `.bak` path, and a status (`migrated`, `not_needed`, `missing`, `version_unknown`).
- A `.bak` of the input and no `.tmp` residue. A failed plan leaves the save and library untouched.
- For a migrated `.tsbp`: new package bytes, a new semantic BLAKE3 hash, and a new library entry. The old package stays content-addressed. Placement records are repointed only in the same explicit save commit.
- A D-036 `compatible` load writes nothing. Only a later save or a D-037 migration writes.

### 6.4 Deterministic fixture and test plan (not yet implemented)

> [!note] Not committed
> No fixture, command, or golden below exists. This is the acceptance matrix for the loader wave after both ADRs are accepted; D-037's sequencing names the migration fixtures as its acceptance gate.

Proposed fixture packs (names are placeholders for the plan, not shipped identifiers):

| Fixture | Contents |
|---|---|
| `pack-v1` | `content_version: 1`; material `mig:roof`, prop `mig:stack`, room `mig:room` |
| `pack-v2-rename` | `content_version: 2`; migration 1→2: `materials {"mig:roof": "mig:roofing"}`, `props {"mig:stack": "mig:smokestack"}`; no compatibility list |
| `pack-v2-remove` | `content_version: 2`; `mig:stack` has no target |
| `pack-v2-kind` | `content_version: 2`; `mig:roof` is now a prop and the `materials` map targets `mig:roof` |
| `pack-v2-namespace` | `content_version: 2`; `materials {"mig:roof": "other:roof"}` |
| `pack-v2-collision` | `content_version: 2`; `mig:roof` and `mig:roof2` both map to `mig:roofing` |
| `pack-v2-compat` | `content_version: 2` with an empty 1→2 step; same IDs as v1 but one changed cost; declares the exact v1 pack/registry pair in `compatible_pack_checksums` plus a `compatibility_reason` |
| `pack-v2-compat-map` | The `pack-v2-rename` 1→2 map, and also declares the exact v1 pair |
| `pack-v2-compat-wrong-registry` | Lists the v1 pack checksum with a different registry checksum |

Golden saves: `save-packv1-rename.json`, `save-packv1-remove.json`, `save-packv1-kind.json`, `save-server-v3-rename.json`, and `save-base-v1.json`, each with a fixed seed and tick and referencing the old IDs; plus one `blueprint-v1-old-id.tsbp`. "A pack-v1 save" below means a save written with `pack-v1` (outer v2 identity), not an outer format v1 save; `save-base-v1` is the base-only outer v1 save. Every case runs twice and compares canonical output.

| # | Case | Setup | Expected | Writes? |
|---|---|---|---|---|
| 1 | Exact identity | pack-v1 save + `pack-v1` | loads, `content_identity_status=match` | no |
| 2 | Unlisted prior | pack-v1 save + `pack-v2-rename` | `content_pack_checksum_mismatch` (bridge) / `save.content_mismatch` (v3) | no |
| 3 | Listed prior, no opt-in | + `pack-v2-compat` | same as 2 | no |
| 4 | Listed prior + opt-in | + `pack-v2-compat` + flag | `compatible`; the result records the prior checksums and version; an explicit migration reports `not_needed` | no |
| 5 | Listed + opt-in + map | + `pack-v2-compat-map` + flag | `content_migration_required` | no |
| 6 | Explicit apply | case 5 + rewrite command | `migrated`; new IDs; current identity; `.bak` retained | yes (new file or overwrite + `.bak`) |
| 7 | Re-run | case 6 again | `not_needed` | no |
| 8 | Removal | pack-v1 save + `pack-v2-remove` | `content_migration_missing` naming the kind and ID | no |
| 9 | Kind change | pack-v1 save + `pack-v2-kind` | `content_migration_missing` | no |
| 10 | Namespace map | + `pack-v2-namespace` | manifest refused; code open | no |
| 11 | Target collision | + `pack-v2-collision` | plan refused; code open | no |
| 12 | Missing pack, read-only | pack-v1 save, no pack, D-035 flag | load succeeds read-only; identity retained; every save returns `content_read_only` | no |
| 13 | Pack rename | save records `pack-v1`, active manifest has another id | `content_pack_mismatch` | no |
| 14 | Pack split | save records one pack, selection resolves two | `content_pack_mismatch` / `content_multiple_packs_unsupported` | no |
| 15 | Wrong registry pair | `pack-v2-compat-wrong-registry` | `content_registry_checksum_mismatch` | no |
| 16 | Blueprint | `blueprint-v1-old-id.tsbp` | repacked with a new hash and library entry; old package retained; placement repointed in the same commit | yes |
| 17 | Base-only | `save-base-v1` + a base rename | `content_migration_required`, then rewrite (needs the base content version field) | no, then yes |
| 18 | Unknown source version | save identity with no resolvable source version | `content_migration_version_unknown` | no |

Determinism rules:

- Fixed pack bytes, save seed and tick, sorted IDs; no wall clock, network, locale, or filesystem order.
- Compare canonical JSON and the identity checksum, not absolute paths.
- Two runs must be byte-identical. A failure leaves the input hash unchanged and rotates no `.bak`.
- The migrated save checksum is pinned as a golden.
- Levels: unit for map parsing and source-version lookup, golden for save identity, integration for the rewrite command, server and bridge tests for the refusals.

### 6.5 Remaining open questions

Linked to Q-116/Q-118; none is answered here, and no new Q ID is claimed.

1. **Which version is authoritative?** `content_version` (D-037 integer), manifest `version` (semver-like), and `pack_version` (D-045 v3) are three different values. Which one does source-version lookup use, and must `pack_version` equal the manifest version? (Q-116, Q-118)
2. **Which envelope does a migration operate on?** D-036/D-037 name the D-034 FNV-1a identity, while the server writes v3 BLAKE3 `documents_checksum`. Does the command handle both, and how is `documents_checksum` recomputed and verified after a rewrite? (Q-118)
3. **Source version for exact or base-only saves.** D-036's prior `content_version` exists only in a compatibility entry. An exact load, or a base-only save, has no source version until the save schema records one; base content version recording is a prerequisite. (Q-116, Q-118)
4. **Pack rename/split/merge ownership.** Both ADRs exclude it. Is the proposed D-056 rebind sufficient for a rename, and does a split or merge need a new ADR plus a Q-127 multi-pack decision? (Q-116)
5. **Out-of-namespace refusal code.** D-037 forbids a pack mapping to `base` or another pack but names no code for refusing the manifest. Which existing code applies, or is a new one needed? (Q-118)
6. **Migration target collisions and error precedence.** Two old IDs mapping to one target, or a target already used by a record, must refuse the plan. D-037 names no code and does not say whether `content_migration_missing` or `content_migration_version_unknown` wins when both apply. (Q-118)
7. **`.tsbp` content version.** Recording it changes package metadata and therefore new package hashes; old packages have none. Is the package format version bumped (D-027 v1), and are old packages always `content_migration_version_unknown` unless the pack lists the prior identity? (Q-118)
8. **Formats beyond three.** D-037 names materials, rooms, and props; this note also defines recipes, buildings, and tech. Do the latter participate in migrations, and who revalidates their cross-references after a rename? (Q-118)
9. **Removal repair.** Who owns the repair path (remove or replace the affected building or package), and is there a per-record report? Read-only inspection cannot save, and a migration cannot delete. (Q-118)

### 6.6 Planned implementation order (after acceptance)

Not started. Each step is a separate slice with its own worktree and PR.

1. Manifest parse/validate only: `content_version`, `migrations`, `compatible_pack_checksums` (16 entries proposed), and `compatibility_reason` (512 characters proposed). Refuse unknown formats, non-monotonic or duplicate steps, cycles, empty or wildcard targets, and out-of-namespace targets. Nothing consumes the fields yet.
2. Record the base content version in the save schema (a D-037 prerequisite) and the `.tsbp` content version (a D-027 format review).
3. In-memory resolver: source-version lookup, per-format map application, and a plan summary with no write. World records and `.tsbp` metadata use the same map.
4. Explicit rewrite command in the bridge/server/CLI: preview, confirmation, atomic write with `.bak`, no partial commit, and `not_needed` on a re-run.
5. D-036 opt-in load path: `world_load_content_compatible(path, expected_seed, true)` and `--accept-compatible-pack`, status `compatible`, no rewrite.
6. The §6.4 fixture matrix and a CI gate. Only then is D-037's acceptance gate met.

The order keeps the map and source version testable without writing, makes the rewrite the only mutating step, and proves with the same fixtures that a D-036 accepted prior pair is never treated as an exact match.
