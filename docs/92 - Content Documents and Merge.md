---
title: Content Documents and Merge
project: Townsmith
status: active
updated: 2026-12-05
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

The merge is data-structure only. Nothing applies the result to the live registry, a save, the server, or Godot yet.

## 4. Tests

`crates/core_city/src/content_docs.rs` covers the real example and Copper Age packs, missing files, partial packs, malformed JSON, unknown fields, negative numbers, non-UTF-8, versions 0 and 2, duplicate IDs, cross-kind IDs, malformed ID forms, the 4 MiB and 4,096-entry bounds, and directory errors.

`crates/core_city/src/content_merge.rs` covers disjoint merges, identical duplicates, conflicting definitions (including the new building kind), determinism, document-error propagation, and the real two-pack merge (19 definitions: 6 materials, 6 props, 4 rooms, 1 recipe, 1 building, 1 tech node).

## 5. Non-goals

- Recipes, buildings, and tech trees.
- Compiling a merged document set into the registry or the world.
- Save identity, migration, or `D-036`/`D-037` compatibility paths.
- A mod-manager UI or any enable/disable/reorder control.

Those are later Phase 7 slices; see [[91 - Phase 7 Modding Plan]].
