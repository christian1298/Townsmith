---
title: Modding and Resource Packs
project: Townsmith
status: active
updated: 2026-12-25
tags:
  - townsmith
  - modding
  - content
---

# 06 — Modding and Resource Packs

> [!decision] D-006 — Data-first content, namespaced IDs (accepted 2026-12-03)
> All game content is defined in data with namespaced IDs (`base:oak_plank`, `mymod:copper_roof`). Mods add content through a registry, not by editing core files. Resource packs override presentation only.
>
> Shipped: namespaced registry lookup with duplicate id/namespace rejection, pack `provides`/`requires`, deterministic `resolve_load_order` with exact version pins, transitive selection closure with `base` no-op and D-034 identity refusal when a required pack changes the pack set, and `townsmith-content check`. Remaining: merge/conflict application, resource-pack assets, schema validation for buildings/recipes/tech, and sandboxed scripts ([[91 - Phase 7 Modding Plan]]).

## 1. Goals

- **Full content modding:** new materials, blocks, props, buildings, rooms, jobs, recipes, resources, needs, ages, tech nodes, policies, biomes, and UI themes.
- **Behavior modding:** mods can react to events and add gameplay logic, not just data.
- **Resource packs:** players can replace textures, sounds, fonts, UI, and shaders without changing gameplay.
- **Multiplayer-safe:** servers declare required content; clients verify it. Resource packs can differ.
- **Save-safe:** adding or removing mods must not corrupt saves; missing content degrades gracefully.
- **Long-lived:** a documented, versioned API that survives game updates.

## 2. Principles

1. **Data first, code last.** Most mods should be JSON + assets. Scripting is for behavior that data cannot express.
2. **Namespaced IDs.** Every content ID is `namespace:path`. The base game uses `base:`. Mods use their own namespace. No collisions.
3. **No core file edits.** Mods register content; they do not overwrite `res://` files. Resource packs are the only exception, and only for presentation.
4. **Explicit dependencies.** A mod declares the game version, API version, and other mods it needs.
5. **Deterministic and server-authoritative.** Mod behavior that affects simulation must run on the server; clients receive results.
6. **Sandbox by default.** Untrusted mods do not get filesystem, network, or native code access.
7. **Graceful failure.** A broken mod should produce a readable error and disable itself, not crash the game or corrupt the save.

## 3. Content types

| Type | Examples | Defined by |
|---|---|---|
| **Material** | Oak plank, brick, steel, glass, copper | JSON |
| **Block / voxel** | Structural block, decorative block, foliage | JSON |
| **Prop** | Bed, stove, toilet, sofa, machine, shelf, door, stair | JSON + model |
| **Room type** | Bedroom, kitchen, bathroom, workshop, shop floor | JSON + rules |
| **Building / blueprint** | House, bakery, factory, school | `.tsbp` + JSON metadata |
| **Job** | Baker, lumberjack, farmer, hunter, miner, teacher | JSON + behavior hooks |
| **Trade** | Carpenter, mason, electrician, plumber, HVAC technician, inspector | JSON + skill/education |
| **Construction phase** | Foundation, structure, envelope, rough-in, commissioning | JSON + requirements |
| **Construction method** | Timber frame, brick masonry, steel frame, prefab | JSON + phase graph |
| **Structural system** | Timber frame, load-bearing stone, half-timber, brick, concrete frame, steel frame | JSON + max stories/height/span |
| **Basement type** | Cellar, utility basement, parking, transit | JSON + depth/requirements |
| **Recipe** | Smelt copper, bake bread, mill logs, butcher meat | JSON |
| **Resource** | Timber, stone, copper ore, grain, meat, bread | JSON |
| **Need** | Hunger, rest, hygiene, fun | JSON + behavior hooks |
| **Age** | Wood, masonry, industrial, modern, information | JSON |
| **Season** | Spring, summer, autumn, winter; growth/migration effects | JSON |
| **Tech node** | Masonry, electricity, steel framing | JSON |
| **Policy** | Recycling, water restriction, tax break | JSON + behavior hooks |
| **Tree species** | Oak, pine, birch, fruit tree | JSON + growth rules + model |
| **Crop** | Wheat, potatoes, flax, grapes | JSON + growth rules + model |
| **Livestock** | Cow, chicken, sheep, pig | JSON + needs + products |
| **Wildlife** | Deer, boar, rabbit, wolf, fox | JSON + habitat + behavior |
| **Biome / terrain** | Forest, plains, hills, coast, river valley | JSON + worldgen generator |
| **Worldgen feature** | Ore vein, lake, ruin, grove | JSON + placement rules |
| **UI theme** | Colors, fonts, icons | Resource pack |
| **Localization** | Strings for any content | JSON |

## 3.1 Worldgen modding

Worldgen is content, but it is held to a stricter standard because saves depend on it.

- **Seed + generator version:** every save records the world seed and the worldgen version. Changing the generator can invalidate terrain edits.
- **Data-driven layers:** biomes, features, resource distribution, tree/crop spawns, and wildlife habitats are JSON definitions with deterministic placement rules.
- **Deterministic:** the same seed + mod set + worldgen version must produce the same world on every machine.
- **Optional scripted generators:** complex biome shapes can use a sandboxed WASM generator with a fixed API; native generators are trusted-only.
- **Additive by default:** mods should add biomes/features, not rewrite the base world. A "world replacement" mod is a separate, explicit game mode.
- **Compatibility:** the mod manager reports worldgen conflicts; a save with missing worldgen content loads a placeholder biome and warns.
- **Performance:** worldgen runs on worker threads; a mod generator gets a chunk budget and must not block streaming.

See Q-072.

### 3.2 Content schema v1 (draft)

The first data contracts are in `content/`:

- `content/schema/{material,room,prop}.schema.json` — draft 2020-12 schemas with namespaced IDs (`^[a-z0-9_]+:[a-z0-9_./-]+$`), required `format_version: 1`, `name_key`, and draft markers.
- `content/base/{materials,rooms,props}.json` — 8 materials, 7 room types, and 8 props tagged `draft: true`; prop `allowed_rooms` references room IDs.
- `scripts/check_content_schema.py` — stdlib validator for structure, duplicate IDs, namespaced IDs, prop -> room cross-references, mod manifests, and pack content. `--json` emits one deterministic compact single-line JSON report; default text markers and exit codes are unchanged. `--self-test` covers valid, duplicate, bad-reference, bad-density, bad-version, wrong-namespace, duplicate-with-base, missing-pack, and bad-pack-room fixtures plus JSON success, schema/IO failure, strict flags, determinism, bounds, and unchanged text output.
- `scripts/check.sh` runs it after the locale gate.
- `core_city::registry` loads the same three base documents at compile time (`ContentRegistry::base()`), validates namespaced IDs, duplicate IDs, numbers, tags, and prop → room references, and indexes definitions by ID. Stable base checksum `c2df0f242f5e78d2`; 14 registry tests.

Current output: `CONTENT_SCHEMA files=4 entries=41 status=ok`; self-test `cases=28 status=ok`. Entries are 23 base definitions, two authoring manifests, and 16 pack material/room/prop definitions (8 example, 8 Copper Age demo); the Copper Age recipe, building, and tech documents are validated by `townsmith-content validate`, not by this material/room/prop gate. The script counts material, room, and prop entries only; the Copper Age pack also ships one recipe, one building, and one tech node, which `townsmith-content validate` checks.

#### Schema check JSON report (`--json`)

`./scripts/check_content_schema.py --json` replaces the text markers with one compact, single-line JSON object on stdout (sorted keys, no timestamps, no root path on success):

```json
{"definitions":39,"documents":11,"entries":41,"errors":[],"errors_count":0,"errors_truncated":false,"files":4,"packs":2,"schema":1,"status":"ok","warnings":[],"warnings_count":0,"warnings_truncated":false}
```

| Key | Meaning |
| --- | --- |
| `schema` | JSON report schema version, currently `1`. |
| `status` | `ok`, `failed` (validator errors; exit 1), or `error` (argument/operational error; exit 2). |
| `files` | Schema files loaded and checked (same `files` count as the text marker). |
| `packs` | Authoring pack manifests loaded and checked. |
| `documents` | Content documents loaded and checked: base documents, manifests, and pack content documents (schema files are counted by `files`). |
| `definitions` | Material, room, and prop definitions checked. |
| `entries` | Legacy text-marker total: `definitions` plus loaded manifests. |
| `errors` | Bounded list of deterministic error objects `{where, message}` in checker order. |
| `errors_count` | Total error count before truncation. |
| `errors_truncated` | `true` when `errors` was capped at 50 entries. |
| `warnings`, `warnings_count`, `warnings_truncated` | Reserved warning list/counts; the current checker emits no warnings. |

Error fields are bounded (`where` to 256 characters, `message` to 512 characters, with `...` truncation) and error entries are capped at 50 in existing checker order; `packs`, `documents`, `definitions`, `entries`, and `errors_count` stay exact even when the list is truncated.

Validation failures (bad schema/content, missing files, malformed JSON, unreadable root) exit 1 and produce a `status: "failed"` report with the same checker error order:

```json
{"definitions":6,"documents":7,"entries":7,"errors":[{"message":"allowed_rooms references unknown room 'base:missing'","where":"<root>/content/base/props.json props[0]"}],"errors_count":1,"errors_truncated":false,"files":4,"packs":1,"schema":1,"status":"failed","warnings":[],"warnings_count":0,"warnings_truncated":false}
```

Argument and operational errors exit 2 and produce a compact bounded object:

```json
{"code":"invalid_arguments","definitions":0,"documents":0,"entries":0,"errors":[{"message":"--json does not take a value","where":"arguments"}],"errors_count":1,"errors_truncated":false,"files":0,"message":"--json does not take a value","packs":0,"schema":1,"status":"error","warnings":[],"warnings_count":0,"warnings_truncated":false}
```

Strict CLI parsing rejects `--json=VALUE`, duplicate `--json`, unknown flags, and stray positional arguments with exit 2. `--self-test` cannot be combined with `--json` (exit 2). Without `--json`, the existing text markers (`CONTENT_SCHEMA ...`, `CONTENT_SCHEMA_ERROR ...`, `CONTENT_SCHEMA_SELFTEST ...`) and exit codes are unchanged.

> [!warning] Contract, not runtime
> The runtime registry loads and validates the bundled base content. A v0 mod manifest (`core_city::manifest`) parses `content/mods/*.mod.json`, validates namespaced IDs, semver-like versions, safe relative content paths, dependency sets/cycles, and duplicate content IDs across registries; `validate_set`/`merged_content` are in-memory only (checksum `7d907860f7e7d20d` for the example). `validate_set` also caps a set at 10,000 manifests (`TooManyManifests`) and a dependency chain at 512 manifests (`DependencyDepthExceeded`), so oversized or deeply chained graphs fail with a stable error before the recursive cycle walk can exhaust the stack.
>
> `core_city::pack::ContentPack` adds the first in-memory pack: `from_json(manifest, materials, rooms, props)` validates the pack registry, requires every content ID to use the manifest's namespace (the part before the first `:`; `base` is reserved), and rejects collisions with base content. `merged_with_base()` returns a merged registry (no overrides, no load-order wins) with pack checksum `ad4c645869a411ed` and merged checksum `330a538d07805b50` for the example (8 pack definitions, 31 merged). Pack content is validated in isolation, so pack props cannot reference base rooms in v0.
>
> `ContentPack::from_dir(path)` loads the same pack from a mod directory (`mod.json`, or exactly one `*.mod.json`, plus the manifest content paths). It canonicalizes and confines every path under the mod root (rejecting absolute/`..`/symlink escapes), enforces UTF-8, 2 MiB per file and 8 MiB total, then delegates to `from_json`. `load_dir_with_base(path)` merges after validation. This is local loading only: no downloads, ZIP/Workshop packaging, scripts, native code, save references, cross-mod references, hot reload, or balance tuning. D-006 is **Accepted** (2026-12-03); discovery and deterministic load order ship in `content_loader.rs`, while merge/conflict application and scripts remain out of scope here. Values in `content/base/` are placeholders, not campaign balance.

## 4. Mod package format

```
example_copper_age/
├── mod.json
├── content/
│   ├── materials/copper.json
│   ├── props/copper_smelter.json
│   ├── recipes/smelt_copper.json
│   └── ages/copper.json
├── blueprints/
│   └── copper_smelter.tsbp
├── textures/
│   └── copper_roof.png
├── sounds/
│   └── smelter_loop.ogg
├── scripts/
│   └── main.lua
├── locales/
│   └── en.json
└── README.md
```

### `mod.json`

```json
{
  "id": "example:copper_age",
  "name": "Copper Age",
  "version": "1.0.0",
  "game_version": ">=0.1.0 <0.2.0",
  "api_version": 1,
  "authors": ["Example Author"],
  "description": "Adds copper, a smelter, and a copper roof material.",
  "dependencies": ["base>=0.1.0"],
  "optional_dependencies": [],
  "load_order": 100,
  "entry": "scripts/main.lua",
  "permissions": ["content.register", "events.city_tick"]
}
```

| Field | Purpose |
|---|---|
| `id` | Namespaced mod ID; also the content namespace |
| `version` | Semver |
| `game_version` | Semver range of compatible game versions |
| `api_version` | Modding API generation; breaking changes bump it |
| `dependencies` | Required mods and versions |
| `load_order` | Tie-breaker within the dependency graph |
| `entry` | Optional script entry point |
| `permissions` | Capabilities requested by the mod (see Section 7) |

### Content definition example

```json
{
  "id": "example:copper_roof",
  "type": "material",
  "display_name": "Copper Roof",
  "palette_color": "#b87333",
  "texture": "example:textures/copper_roof",
  "cost_per_liter": 2.4,
  "density_kg_per_liter": 8.9,
  "strength": 6,
  "max_cantilever_m": 2.0,
  "fire_risk": 0.0,
  "insulation": 0.4,
  "age": "industrial",
  "tags": ["metal", "roof", "conductive"]
}
```

```json
{
  "id": "example:smelt_copper",
  "type": "recipe",
  "building": "example:copper_smelter",
  "inputs": [{ "id": "base:copper_ore", "amount": 10 }],
  "outputs": [{ "id": "example:copper_ingot", "amount": 4 }],
  "time_seconds": 30,
  "workers": 2,
  "power_kw": 5
}
```

## 5. Content registry and loader

### Load sequence

1. **Discover** mods in the `mods/` directory, subscribed Workshop items, and server-provided bundles.
2. **Parse** `mod.json`; validate against the manifest schema.
3. **Check versions:** game version range, API version, dependency ranges.
4. **Resolve dependencies:** topological sort; detect missing, conflicting, or cyclic dependencies.
5. **Mount assets** into a virtual filesystem (`mod://<id>/...`); never overwrite core files.
6. **Register content** into typed registries: materials, props, recipes, ages, etc.
7. **Validate cross-references:** every recipe input exists; every material referenced by a block exists; every building's props exist; no duplicate IDs.
8. **Run migrations** if loading an older content version.
9. **Compute a content hash** for the manifest and multiplayer checks.
10. **Report** errors and warnings in the mod manager UI.

### Conflict rules

- Duplicate IDs: the later mod cannot silently replace an existing ID. It must use a new ID or declare an explicit override (allowed only for resource packs and, with a warning, for data patches).
- Missing dependencies: disable the mod and show a clear error.
- Version mismatch: disable with a message; do not attempt partial loading.
- Oversized or pathological graphs: `validate_set` rejects more than 10,000 manifests (`TooManyManifests`) and dependency chains deeper than 512 manifests (`DependencyDepthExceeded`); reject the set and report the error rather than traversing it.
- Broken blueprint: load a placeholder, preserve the instance, and let the player repair or remove it.

### Content hash

- Canonical hash over all IDs, definitions, and asset references.
- Used for multiplayer manifests, save compatibility, and mod update detection.
- Resource packs have their own hash; they do not affect the content hash because they are presentation-only.

### 5.1 Runtime registry (bridge, local only)

`TownsmithCore` owns a bridge-only content slot that opens on `ContentRegistry::base()`. D-034 (accepted 2026-11-23) records one summary identity in a content-bound world save; no content definition or path is written. The pack, merged registry, and base checksums are exposed by the summary and unchanged by save/load. See §5.3.

| Method | Returns | Purpose |
|---|---|---|
| `content_load_dir(path)` | `Dictionary` | Load one absolute local mod directory through `ContentPack::from_dir` + `merged_with_base`; replace the live registry only after the pack and merge validate |
| `content_registry_summary()` | `Dictionary` | Read-only `ok`, `format_version`, `materials`, `rooms`, `props`, `total`, `packs`, `checksum`, `pack_id`, `namespace`, `pack_checksum`, `registry_checksum`, `base_checksum` |
| `content_registry_clear()` | `bool` | Drop the live pack and restore the bundled base registry |

- `content_load_dir` requires a non-empty absolute path with no `..`. The pack loader then confines every manifest content path under the mod directory, rejects symlink escapes before reading, requires UTF-8, caps one file at 2 MiB and the manifest plus three documents at 8 MiB, and enforces the manifest namespace plus base-collision rules.
- A failed load returns `{ ok: false, error_code, error }` with a stable code (`content_directory_missing`, `content_not_a_directory`, `content_invalid_manifest`, `content_path_escape`, `content_file_too_large`, `content_not_utf8`, `content_duplicate_id`, …) and leaves the previous registry untouched, including a failed first load.
- The checksum is the existing `ContentRegistry::checksum()` of the live registry, 16 lowercase hex digits. Base is `c2df0f242f5e78d2`; the example pack merged after base is `330a538d07805b50`; the example pack's own checksum is `ad4c645869a411ed`. The summary also exposes `pack_id`, `namespace`, `pack_checksum`, `registry_checksum` (alias of `checksum`), and `base_checksum`.
- One local pack is live at a time (`packs` is `0` or `1`); a successful load replaces the previous pack rather than stacking. A later mod-set loader can own multiple packs and load order.
- Scope: explicit local loading only. No discovery, downloads, ZIP/Workshop packages, scripts, native code, hot reload, cross-mod references, migrations, or dependency/load-order resolution. The save identity is covered in §5.3; it records checksums only, not content. D-006 is **Accepted** (2026-12-03); this section keeps its narrower explicit-local-load scope.
- Covered by the 14 runtime-registry `godot_ext` tests (base counts and checksum, a valid merge, repeated-load determinism, clear, and the missing/non-directory/path/symlink/size/UTF-8/manifest/duplicate failure cases) plus the §5.3 identity tests.

### 5.2 Local blueprint library

`core_blueprint::BlueprintLibrary` is the local storage foundation for sharing blueprints. It stores validated `.tsbp` packages by their **semantic** `blake3:<hex>` content hash under `<root>/<first-two-hash-hex>/<hash-hex>.tsbp`. The explicit absolute root must already exist and is canonicalized once. There is no discovery, auto-download, Workshop/ZIP packaging, script/native execution, or hot reload.

| Bridge method | Returns | Purpose |
|---|---|---|
| `blueprint_library_summary(root_path)` | `Dictionary` | Read-only `ok`, `count`, `total_bytes`, `checksum` |
| `blueprint_library_insert(root_path, tsbp_path)` | `Dictionary` | Validate one absolute `.tsbp` and store it; `ok`, `hash`, `path`, `inserted`, counts, checksum |
| `blueprint_library_resolve(root_path, hash)` | `Dictionary` | `ok`, `path`, `exists` for a canonical `blake3:<hex>` hash |

- The address is the package's existing content hash, so the library is compatible with the hash already recorded for placements. Disk names drop the `blake3:` prefix for Windows compatibility.
- Identical bytes under an existing hash are a no-op; different bytes under that hash are rejected rather than overwritten, including differences in unauthenticated entries such as `thumbnail.png`. A failed insert leaves the library unchanged, removes its temp file, and removes an empty shard it created.
- Limits: one package is capped at `MAX_PACKAGE_BYTES` = **96 MiB** before it is read. Roots and package sources must be absolute without `.`/`..`; hashes must be exactly `blake3:` plus 64 lowercase hex digits; shard and entry paths are canonicalized and symlink escapes are rejected. Publication uses a temp file plus a no-clobber hard link.
- Errors are stable and do not throw: `invalid_blueprint_library_root`, `blueprint_library_root_missing`, `blueprint_library_not_a_directory`, `invalid_blueprint_library_hash`, `invalid_blueprint_path`, `blueprint_library_missing_file`, `blueprint_library_not_a_file`, `blueprint_library_invalid_package`, `blueprint_library_too_large`, `blueprint_library_path_escape`, `blueprint_library_collision`, and `blueprint_library_io`.
- **Optional save references (opt-in).** A plain `world_save` still writes the absolute `blueprint_path` and no reference, so legacy JSON stays byte-identical. `world_save_with_library(path, library_root)` copies every unique placement package into the explicit absolute sidecar library and stamps each saved record with `blueprint_ref = "tsbp:blake3:<64hex>"`; the recorded path remains as the legacy fallback and the library root never enters the JSON. `world_load_with_library` resolves reference-first — a valid `blueprint_ref` that resolves in the library is used even when the recorded path also works — and a reference is never treated as a path. A legacy record without a reference uses `blueprint_path`, then the library by `blueprint_hash`. It never rewrites the save and reports `resolved_references` / `legacy_path_fallbacks`. There is no discovery, auto-download, root inference, or automatic path migration; a plain `world_load` stays non-portable.
- Covered by 21 `core_blueprint` integration tests and the `godot_ext` bridge suite, including 13 library insert/resolve tests and 17 reference save/load tests added by #311.

### 5.3 Save references (D-034, accepted; bridge v1)

> [!success] Implemented at the bridge level (2026-11-23)
> The runtime registry stays bridge state, but a world save written while one pack is live now carries a summary identity. Base-only saves remain byte-identical. The server, protocol, and `ServerSave` are unchanged.

A world save carries one optional top-level object when a pack is live:

```json
"content": {
  "format_version": 1,
  "pack_id": "example:copper_age",
  "pack_checksum": "ad4c645869a411ed",
  "registry_checksum": "330a538d07805b50"
}
```

- **Base-only saves omit the key** and keep outer `format_version: 1`, so their bytes, goldens, and checksums do not change. A save with a pack uses outer `format_version: 2`; a pre-D-034 reader rejects v2 instead of ignoring the identity. `pack_id` is the manifest ID in either form (`mymod` or `mymod:pack`); `base` is never recorded.
- On load, the pack ID and both checksums must match the live registry before any store or placement is mutated. The v2 object is removed and `format_version` is set back to `1` in memory for the existing parsers; the file is not rewritten, and the same records produce the same placement/store checksums.
- A content-bound world keeps its identity across a load/save cycle. Saving without the pack, or with a different pack, is refused rather than silently unpinned. `world_clear_placements` also clears the remembered identity.
- **Packs remain one at a time.** The save object describes the single `content_load_dir` pack merged after base; it is not a multi-pack list or load order. `content_multiple_packs_unsupported` blocks save/load if the registry ever reports more than one.
- **Stable rejection codes.** `content_save_requires_pack`, `content_save_pack_mismatch`, `content_pack_mismatch`, `content_pack_checksum_mismatch`, `content_registry_checksum_mismatch`, `content_pack_missing`, `content_multiple_packs_unsupported`, `content_identity_required`, `content_identity_unexpected`, `content_identity_unsupported`, `content_identity_invalid`, and `content_degraded_unsupported`. Malformed save JSON keeps `corrupt_save`. There is no substitution and no auto-download.
- **Read-only inspection is opt-in (D-035).** `world_load_content_checked(path, expected_seed, accept_missing_content)` delegates to normal `world_load` when `false`; `true` opens a missing or mismatched pack read-only, retains the recorded identity, keeps unknown IDs opaque, and refuses saves with `content_read_only`. The server CLI flag and client mismatch screen remain open (Q-117). Pack compatibility and content-ID migration are proposed in D-036/D-037; see §5.4.
- The save result adds `content_bound`, `content_identity_status` (`absent`/`new`/`match`), `content_pack_id`, `content_pack_checksum`, `content_registry_checksum`, and `content_format_version`. The load result adds `content_identity_status` (`absent`/`legacy_unbound`/`match`), the same pack/checksum fields, and `content_format_version` (`0` when none is recorded).
- A **legacy v1** save loaded with a pack is allowed as `legacy_unbound`; the next save records the active pack. A v1 save with `content` is `content_identity_unexpected`; a v2 save without it is `content_identity_required`.
- The identity object does not replace per-package `dependencies.mods` or per-ID validation. `.tsbp` metadata remains the package-level hint, and its current loader still rejects non-empty mod dependencies. No path is written or inferred.

See [[10 - Decisions]] D-034 and [[12 - Technical Architecture]] §7; bridge details are in [[42 - World Placement Bridge]] §3.

### 5.4 Compatibility and migrations (proposed)

> [!warning] Proposed, not implemented
> [[10 - Decisions]] D-036 (pack compatibility) and D-037 (content-ID migrations) are **Proposed** as of 2026-11-24. No loader carries either behavior: the runtime registry has no compatibility list or migration table, there is no migration command, and no save is rewritten by a load.

- **Exact identity stays the default.** A normal load still requires the exact `pack_id`, `pack_checksum`, and `registry_checksum` (D-034). A pack may declare a bounded list of prior `pack_checksum`/`registry_checksum` pairs plus a non-empty `compatibility_reason`; a prior pair loads only with an explicit per-load opt-in, and the load result records the accepted prior checksum. There are no semver ranges, wildcards, or auto-accept.
- **Migrations are explicit and versioned.** Each pack manifest declares a monotonic `content_version` and per-format `from -> to` ID maps for every prior version; base migrations ship with the game. A normal load never applies them. Unmapped IDs fail the load; nothing is substituted or deleted. Applying a migration is an explicit save rewrite that reports a summary, and saves and `.tsbp` blueprints use the same map.
- **Ownership.** The base game owns base IDs and base migrations; each pack owns its namespace and may not map base or another pack's IDs. The server authorizes application; clients never migrate a world.
- Until those ADRs are accepted and implemented, the opt-in read-only inspector (D-035) remains the only non-default load path, and it never writes.

### 5.5 Blueprint dependency kinds (core only)

`.tsbp` metadata declares `dependencies.mods` and `dependencies.resource_packs`. `core_blueprint::dependencies` now exposes a kind-aware check alongside the existing one:

| Item | Purpose |
|---|---|
| `validate(deps, active_ids)` | Unchanged behavior; equivalent to `validate_with(deps, active_ids, None)` |
| `validate_with(deps, active_ids, provider)` | Adds kind-aware resolution through `provider(id, required_kind) -> bool` |
| `DependencyKind::{Mod, ResourcePack}` | Kind passed to the provider |
| `package::load_tsbp_with_dependency_provider(path, active_ids, provider)` | Threads the same provider into package load; `None` is exactly `load_tsbp_with_dependencies` |

- Matching is unchanged: active IDs are trimmed, empty entries and `base` are ignored, and an ID matches by exact equality or by namespace (`mymod` vs `mymod:furniture`).
- **Without a provider**, required mods need only a matching active ID, and every non-empty resource-pack entry fails closed as `MissingResourcePack`. This is the loader behavior that existed before the provider was added.
- **With a provider**, it is called as `provider(active_id, required_kind)` for each normalized active ID that matches the requirement. A declared mod is satisfied only when the provider reports `Mod`; a declared resource pack only when it reports `ResourcePack`. A mismatch reports `MissingMod` for a declared mod and `MissingResourcePack` for a declared pack, so the reason still names the declaration that failed. The provider does not add IDs or resolve namespaces, so an ID absent from `active_ids` still fails.
- Issues keep the deterministic `(id, reason)` order with mods before packs for the same ID, and are deduplicated.
- Scope: core API only. `package::load_tsbp`, `load_tsbp_with_dependencies`, and the in-memory byte loaders still pass `None` and keep their exact behavior and bytes; only the new `load_tsbp_with_dependency_provider` reaches the kind-aware check, and the bridge and server pass no provider. There is no registry wiring, download, or save/network change here. D-006 is **Accepted** (2026-12-03); pack discovery and load order live in the loader, while registry merge wiring remains Phase 7 work.
- Covered by the 19 `dependencies` module unit tests: the 8 existing cases plus 11 kind-provider cases (match and mismatch in both directions, provider absent, namespace/exact matching, normalized active IDs, provider not adding IDs, and no provider calls for blank or `base` requirements).
- Covered by 3 `package` integration tests: a provider satisfies a declared mod and a declared resource pack, a mismatched kind rejects with the declaration's reason, and `None` matches `load_tsbp_with_dependencies` (including the fail-closed resource pack).

### Loader v1 (2026-12-03)

`crates/core_city/src/content_loader.rs` implements the deterministic discovery and ordering core; it is engine-agnostic and does not load or merge content yet.

- **Manifest.** Each pack directory contains `mod.json` or exactly one `*.mod.json`, at most 2 MiB, UTF-8, unknown fields rejected: `format_version` (must be 1), `id` (`mymod` or `mymod:pack`), `version` (semver-like, compared exactly), optional `namespace` (must match the id), optional `provides` (extra namespaced IDs), optional `requires` (IDs, optionally pinned `id@version`). A pack always provides its own `id`; a token may be provided by only one pack.
- **Discovery.** `discover_packs(dir)` walks the directory in sorted order, skips non-directories, and reports the offending pack path on every failure.
- **Ordering.** `resolve_load_order` runs Kahn's algorithm over `requires`: dependencies first, stable ascending-id tie-break, deterministic regardless of input order. Requirements resolve against pack IDs first, then `provides`; version pins are exact equality (ranges are out of scope for v1).
- **Codes.** `content.io`, `content.directory_missing`, `content.manifest_missing`, `content.ambiguous_manifest`, `content.not_a_file`, `content.not_utf8`, `content.file_too_large`, `content.invalid_manifest`, `content.duplicate_id`, `content.duplicate_namespace`, `content.dependency_missing`, `content.dependency_version`, `content.dependency_cycle`.

Merge/conflict application is covered below; script sandboxing, resource-pack loading, the mod-manager UI, version ranges, and download/Workshop integration remain out of scope for this slice. 26 module tests cover chains, diamonds, cycles, duplicate ids/namespaces, discovery order, malformed manifests, and every error code.

### Merge and conflict application (2026-12-03)

`crates/core_city/src/content_merge.rs` merges pack registries in resolved load order without applying them to a live world.

- `ContentRegistryManifest::from_dir(pack.path)` reads `content_registry.json` (bounded to 1 MiB, UTF-8, validated) and reports `content.registry_io` for unreadable or oversized files.
- `merge_packs(packs)` folds entries keyed by `(kind, id)`. A duplicate is accepted only when the two entries are byte-identical; a different definition fails closed with `content.merge_conflict` naming the kind, the id, and both pack ids. There is no override syntax and no "last wins".
- The result carries the merged manifest, the resolved pack `order`, and a `sources` map from `"<kind>:<id>"` to the supplying pack id. Order and sources are deterministic and independent of input order.
- The merged manifest is re-validated before it is returned, so duplicate claims across kinds still fail with the existing `content.*` codes.

The registry merge is data-structure only: no server or bridge reads it yet, and no pack content reaches the live registry. Pack content documents (`materials.json`, `props.json`, `rooms.json`) merge separately with `merge_content_documents`; see [[92 - Content Documents and Merge]].


### Validator CLI (2026-12-03)

`townsmith-content` is a standalone binary over `core_city::content_loader`; it never touches a world, a save, or Godot.

```bash
cargo run -p townsmith-content -- check content/mods
cargo run -p townsmith-content -- list content/mods --json
```

`validate` goes one step further: it discovers, orders, merges every pack's typed content documents (`materials`, `props`, `rooms`, `recipes`, `buildings`, `tech`), and validates cross-document references. It accepts a positional content root, `--root DIR`, or repeatable `--pack DIR` (validated offline; nothing is written, cached, downloaded, or executed). On success it prints a block:

```text
CONTENT_VALIDATE status=ok packs=2 documents=9 keys=19 order=copper:age,example:copper_age
PACK id=copper:age version=0.1.0 documents=6
PACK id=example:copper_age version=0.1.0 documents=3
```

On failure it prints one `CONTENT_VALIDATE status=error code=docs.*|content.* pack=<id|-> detail=<one line>` and exits 1; malformed arguments exit 2. `--json` emits one object with `status`, `packs`, `documents`, `keys`, `order`, and `records`, or `status: "error"`, `code`, `pack`, and `detail`. `resolve` discovers, orders, merges, and builds the runtime definition set (all six kinds), then prints `CONTENT_RESOLVE status=ok packs=N definitions=… materials=… props=… rooms=… recipes=… buildings=… tech=… checksum=blake3:…`; this is the same checksum shape a D-045 save records. `check` discovers packs, resolves the load order, and prints `CONTENT_CHECK status=ok packs=N order=id,id` (or `CONTENT_CHECK status=error code=content.* message=...` with exit code 2). `list` prints one `CONTENT_PACK id=... version=... namespace=... requires=... provides=...` line per pack in load order, then `CONTENT_LIST status=ok packs=N`. All commands accept `--json` and emit a single object with `status`, `packs`, `order`, and, for `list`, `records`; errors emit `status: "error"`, `code`, and `message`. Invalid invocations print `CONTENT_CLI status=error code=usage` to stderr and exit 2. Five integration tests cover valid order/list, JSON, missing dependency, duplicate namespace, and usage errors.

### Structured definitions CLI (Wave 105)

`townsmith-content definitions <dir> [--kind KIND] [--id ID] [--pack ID] [--namespace NS] [--json]` prints the resolved definitions for a base content directory (`content/base`), one pack directory (`content/mods/copper-age`), or a mods root (`content/mods`, `examples/mod`); `--root DIR` and `--pack-dir DIR` force the root or single-pack form. It uses the same loader, merge, validation, and shared core helpers (`definition_value`, `definition_name_key`, `definition_counts`, `documents_checksum`) as `validate`/`resolve` and the bridge, and matches the bridge/server detail fields `kind`, `id`, `name`, `source`, `pack_id`, `pack_version`, and `definition`. All six plural kind labels are accepted; unknown kinds fail with `content.definition_kind` and exit 2. Entries sort by kind then ID, output is read-only and capped at 4,096 entries with `matched`/`returned`/`omitted`/`truncated`/`limit` metadata, and `--json` emits one compact strict-JSON object. Errors are deterministic on stderr (plus one JSON error object on stdout under `--json`). Smoke: `scripts/smoke_content_cli_definitions.sh` (`CONTENT_CLI_DEFINITIONS status=ok checks=589 packs=3 definitions=22 entries=22 kinds=6 base=23 filters=10 errors=5 deterministic=1 checksum=blake3:e2afced390b0897c3a7279b019b1b5f95982efeeb9eb038e694a1115c36b5f27`), run in the CI content job; tests are `cargo test -p townsmith-content`.

### Server content-pack check (2026-12-04)

The server can inspect pack documents at startup without applying them:

```bash
cargo run -p townsmith-server -- --check-content-packs content/mods
cargo run -p townsmith-server -- --listen 47015 --content-packs content/mods
```

Both run `discover_packs` → `resolve_load_order` → `merge_content_documents` and print exactly one line:

```text
SERVER_CONTENT_PACKS packs=2 materials=6 props=6 rooms=4 recipes=1 buildings=1 tech=1 order=copper:age,example:copper_age status=ok
```

`--check-content-packs` exits after printing. `--content-packs` runs the same check before loading a world or binding the listener and then continues; a failure aborts startup. Failures print `SERVER_CONTENT_PACKS status=error code=<content.*|docs.*> message=<...>` to stderr and exit 2.

`--check-content-packs DIR --json` replaces the marker lines with one deterministic single-line JSON object: `{"status":"ok","packs":2,"materials":6,"props":6,"rooms":4,"recipes":1,"buildings":1,"tech":1,"order":["copper:age","example:copper_age"]}`. With `--live-pack ID` it also includes a `live` object (`pack`, `version`, `definitions`, `checksum`) and omits any human markers. On failure stdout carries one bounded error object (`status`, `code`, `message`, detail capped at 512 characters) while the existing human `SERVER_CONTENT_PACKS`/`SERVER_CONTENT_LIVE` error marker stays on stderr; exit 2. A missing directory (`--check-content-packs --json`) is `content.packs_required`, and malformed flags such as `--check-content-packs=DIR` stay `content.packs_argument_invalid`; both still emit JSON when `--json` is present.

The check is **read-only**: it does not select a registry, change a save, stamp content identity, or apply documents to the world. It pins discovery, order, document parsing, merge conflicts, and the same cross-document reference validation as `townsmith-content validate`; an unresolved reference fails startup before the listener binds.

### Copper Age demo pack (2026-12-03)

`content/mods/copper-age/` is a self-contained, data-only demo pack that exercises all six v1 content document kinds. It adds three materials (`copper:copper_ore`, `copper:copper_ingot`, `copper:patinated_copper_roof`), two rooms (`copper:smelter_floor`, `copper:ingot_store`), three props, one recipe (`copper:smelt_copper_ingot`: 4 copper ore → 1 copper ingot in 45 s), one building (`copper:smelter_house`: 3 × 4 cells, one story, both rooms, billed in copper ingot and patinated roof), and one tech node (`copper:copper_smelting`, which unlocks the smelter house). Every reference resolves inside the pack, so `validate` needs no base definitions.

The recipe document has no station or room field in v1, so the recipe's room association is by convention: its `name_key` names the smelt, and the smelter house provides `copper:smelter_floor`. The v1 material/room/prop schemas have no material-slot field, so the copper materials are linked to props and rooms only through `name_key` and tags. The pack's authoring manifest (`copper-age.mod.json`) still lists only the three document paths its v0 schema accepts.

The pack carries two manifests while the authoring and loader schemas remain separate. `content/mods/copper-age.mod.json` (name, description, content paths) is checked by `scripts/check_content_schema.py`; `content/mods/copper-age/mod.json` (id, version, namespace, `provides`) is checked by the loader. The example pack also carries a loader-only `mod.json` so the whole directory resolves.

```bash
cargo run -q -p townsmith-content -- check content/mods
cargo run -q -p townsmith-content -- list content/mods
./scripts/check_content_schema.py
```

Expected: `CONTENT_CHECK status=ok packs=2 order=copper:age,example:copper_age`, `CONTENT_VALIDATE status=ok packs=2 documents=9 keys=19 order=copper:age,example:copper_age` plus two `PACK` lines, and `CONTENT_SCHEMA files=4 entries=41 status=ok`. `check content/mods/copper-age` also exits 0, but it treats the path as a mods root and reports `packs=0`; use `content/mods` to validate the pack.

This is a schema/loader fixture, not the full §12 example. It now covers all six document kinds; applying merged content to a live world remains open ([[91 - Phase 7 Modding Plan]] slices 3–6).

### Bridge pack list (2026-12-04)

`TownsmithCore.content_packs_json(dir: String) -> String` exposes a read-only pack list to the Godot mod manager. It calls `core_city::content_loader::discover_packs` and `resolve_load_order` and nothing else: no content documents are opened, no merge is applied, no pack is loaded or activated, and the live registry, world identity, placements, and saves are untouched. It never panics and never mutates bridge state.

On success it returns one JSON object, with packs in resolved load order:

```json
{"status":"ok","format_version":1,
 "order":["copper:age","example:copper_age"],
 "packs":[{"id":"copper:age","version":"0.1.0","namespace":"copper",
           "requires":[],"provides":["copper:demo"],
           "path":"content/mods/copper-age"}],
 "errors":[]}
```

- `order` is the loader's dependency-first order (ascending-ID tie-break), not directory order.
- `packs` contains one record per ordered pack with `id`, `version`, `namespace`, `requires`, `provides`, and `path`.
- `path` is the path string as discovered: a relative input stays relative and an absolute input stays absolute; the bridge does not canonicalize it.
- `errors` is always `[]` in the success envelope; the loader fails closed instead.
- This reflects loader metadata and ordering only. It is not the merged registry and does not mean the pack content is valid, compatible, or active.

On failure it returns the loader's stable error envelope, for example:

```json
{"status":"error","code":"content.directory_missing","message":"content directory /missing does not exist"}
```

Codes are the `LoadError::code()` values from the loader (`content.io`, `content.directory_missing`, `content.not_a_directory`, `content.manifest_missing`, `content.ambiguous_manifest`, `content.not_a_file`, `content.not_utf8`, `content.file_too_large`, `content.invalid_manifest`, `content.duplicate_id`, `content.duplicate_namespace`, `content.dependency_missing`, `content.dependency_version`, `content.dependency_cycle`). A missing or blank `dir` is `content.directory_missing`, matching the core loader.

Four bridge unit tests cover the real `content/mods` tree (two packs, order `copper:age,example:copper_age`, serialized `requires`/`provides`, relative paths), a missing directory, a malformed manifest, and deterministic repeated output. GDScript is not required for these tests and no live Godot instance is used.

### Mod manager panel (2026-12-12)

`godot/mod_manager.gd` consumes this bridge call by default. Its `--mods-dir <path>` argument selects the directory passed to `content_packs_json` (default `content/mods`); `--mods-json <path>` instead reads a fixture payload, which is also the fallback when the `TownsmithCore` class is not registered (a non-Godot test harness). The panel renders the bridge's resolved `order` and typed `packs` rows through the same path as the fixture, and a `content.*` error envelope is shown as the load error without inventing rows. Each smoke run prints exactly one `MOD_MANAGER_SOURCE source=bridge packs=N` or `MOD_MANAGER_SOURCE source=fixture packs=N` line before `MOD_MANAGER status=...`, and `scripts/smoke_mod_manager.sh` checks the real `content/mods` bridge run against the two-pack fixture.

`--mods-cfg <path>` selects the selection file (default `user://mods.cfg`). The panel itself has a **Save selection**, **Reset to all**, and **Refuse world save…** action, and every row is a focusable enable/disable toggle. Rows stay in the discovered order; there are no reorder controls. `order` remains authoritative for display, and the applied set is the enabled subset of that order. The bridge API has no `enabled` parameter, so the filter is applied in GDScript after the one bridge read; fixtures use the same path.

**Pack filter.** A focusable Search LineEdit and Clear action sit above the pack rows, with a visible `Showing X of Y packs` count and a `No packs match this filter.` no-match state (English-only developer copy, like the rest of the panel). The trimmed, case-insensitive query uses multi-token AND matching across pack id, name, namespace, version, and `requires`/`provides` text; an empty query shows every pack in the authoritative `order`. Filtering is presentation-only: it never changes the enabled set, `mods.cfg`, requirement closure, or world-save refusal. If the selected row is filtered out, selection moves to the first visible row without touching enabled flags; with zero matches, rows are hidden and a list-focused ring falls back to Search while Search/Clear stay reachable. The keyboard/pad focus ring is `search -> clear -> list -> copy -> export -> errors -> reload`; Enter/pad A on a row toggles it, Enter in Search focuses the first visible row, and Escape clears a non-empty query before the existing return-to-list behavior. Typed characters stay in Search and never trigger panel shortcuts such as S/R. Clear restores every row. Headless marker: `MOD_MANAGER_FILTER status=ok checks=69 filter=1 nomatch=1 clear=1 escape=1 selection=1 persist=1 focus=1 pad=1 readonly=1` (`scripts/smoke_mod_manager_filter.sh`; run twice with an isolated config and fixture).

**Pack detail Copy / Export TSV.** The detail panel has focusable **Copy** and **Export TSV** actions (English-only developer copy like the rest of the panel; no `world_i18n` keys). They produce a deterministic 2-column `Field`/`Value` TSV summary of the selected pack model in canonical order: id, name, version, namespace, hash, files, enabled, selected, state, status, detail, message, order index/total, requires and count, dependencies, provides and count, path, missing-from-packs flag, related pack errors, panel error count, total/enabled/applied counts, selection-configured flag, format version, and source. Requires/provides/files/dependencies lists are sorted ascending. Unmodeled fields (for example hash/files/dependencies in a payload that does not carry them) render `— [Missing: <reason>]` rather than a fabricated value. The selected index is used even when the pack filter/search hides the pack from the visible rows. Copy records the exact text headlessly and reports the clipboard unavailable; Export writes atomically via `.tmp` + rename to `user://exports/mod_detail.tsv` (injectable directory; 1,024-row / 1 MiB bounds; explicit absent/no-pack/empty/unavailable/oversize/IO refusals). Left/Right, Tab/Shift+Tab, Enter/Space/pad A, and Ctrl+C (never while Search owns text entry) activate the actions; focus stays on the action across selection/filter/refresh and Escape behavior is unchanged. Copy/export are read-only presentation: they never write `mods.cfg`, change selection, read pack directories, or touch world/wire/save state, and export writes only the output TSV when activated. Headless marker: `MOD_DETAIL_EXPORT status=ok checks=72 copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 readonly=1` (`scripts/smoke_mod_detail_export.sh`; run twice with an isolated XDG_DATA_HOME and fixture `godot/tests/mod_manager/packs_detail.json`).

**Local selection (`user://mods.cfg`).** `godot/mod_selection.gd` stores one stable, trimmed, deduplicated string in discovered order:

```ini
[packs]
enabled="copper:age,example:copper_age"
```

A missing file, a missing key, or an unreadable file means all discovered packs are enabled (the unreadable case also records a warning). An id that is not discovered is ignored with a warning line in the error list and is never written back. An existing key with an empty value is an explicit empty selection. This file is read by a local single-player session; multiplayer stays server-authoritative for pack order and selection, and the footer states that.

**Pack requirements (`requires`).** A loader manifest declares `requires: ["ns:pack", "ns:other@1.2.0"]`: exact pack IDs with an optional exact version pin. `godot/mod_selection.gd` resolves the transitive closure of the selection, pulling required packs in automatically when a dependent is enabled and writing that closure to `mods.cfg`. A missing provider (`content.dependency_missing`), a mismatched pin (`content.dependency_version`), a cycle or self-requirement (`content.dependency_cycle`), and a duplicate provider (`content.duplicate_id`) all name the requiring pack and the dependency; a requirement on the built-in `base` namespace is a no-op. The closure is dependency-first with an ascending-ID tie-break, so it is deterministic. The core API is `core_city::content_loader::resolve_selection_closure`. Disabling a pack that another enabled pack requires does not change state: the panel asks, names the dependent packs and the resulting closure, and only `confirm_disable()` cascades; `cancel_disable()` keeps the selection. Headless marker: `MOD_REQUIRES status=ok checks=53 closure=1 missing=1 version=1 cycle=1 disable=1 identity=1` (`scripts/smoke_mod_requires.sh`).

**World identity refusal.** A saved world's D-034 `content.pack_id` is compared with the active selection before opening. If the recorded pack is disabled, the panel shows the existing `content_mismatch_screen.tscn` path with the missing and extra pack ids and refuses the open. A recorded pack that is enabled but whose closure now adds a newly required pack is also refused (`content_pack_mismatch`): D-034 records one pack, so the world's pack set changed rather than silently growing. Only pack ids are compared locally; the bridge still verifies both checksums on a real content load. No save format changes and nothing is migrated. Marker: `MOD_SELECTION status=ok checks=35 toggle=1 persist=1 apply=1 reset=1 mismatch=1 deny=1` (`scripts/smoke_mod_selection.sh`).

**Deferred.** Live-pack adoption by placement costs and simulation still does not consume the applied set, and the server has no pack-selection command or UI.

### 5.6 Blueprint dependency resolution (browser, 2026-12-21)

`.tsbp` dependencies are content ids (`dependencies.mods`, `dependencies.resource_packs`) without version pins, so resolving them is a graph problem over the local blueprint library, not a registry merge. `core_blueprint::resolve_dependencies(package, library, game_version)` is a pure read-only pass; the standalone browser calls it through `blueprint_library_resolve_dependencies` and records a confirmed result in a session-only activation set.

- **Order.** Dependency-first, Kahn's algorithm with an ascending package-id tie-break. The requested package is excluded, as is every id the active registry already satisfies. The result is independent of library order.
- **Matching.** Exact package id first, then namespace equality (`mymod` vs `mymod:pack`). Identical `(id, hash)` entries collapse.
- **Fail closed.** Stable codes `deps.missing`, `deps.cycle`, `deps.duplicate`, `deps.ambiguous`, `deps.version`, `package.corrupt`. A refused plan returns no order, so nothing can be partially activated.
- **Versions.** A `.tsbp` has no per-package version. `dependencies.game` is checked only when the caller supplies the running version; space-separated comparators are supported and `None` skips the check.
- **Idempotence.** Already-active ids are reported satisfied and never registered twice. `blueprint_library_entries_with_active` feeds the session set back into the catalog and its read-only preview; the browser never writes the library or a world.

## 6. Resource packs

Resource packs change **presentation**, not simulation.

| Can override | Examples |
|---|---|
| Textures | Material faces, props, UI icons |
| Sounds | Ambient loops, UI clicks, construction |
| Fonts | UI and signage |
| UI theme | Colors, spacing, icons, background |
| Shaders | Optional, with a compatibility warning |
| Localization | Strings, names, descriptions |

### Manifest

```json
{
  "id": "example:clean_ui",
  "name": "Clean UI",
  "version": "1.0.0",
  "type": "resource_pack",
  "game_version": ">=0.1.0",
  "overrides": {
    "base:textures/oak_plank": "example:textures/oak_plank_clean",
    "base:ui/theme": "example:ui/theme_clean",
    "base:sounds/ambient_city": "example:sounds/ambient_city_soft"
  }
}
```

- Resource packs are **client-side** and may differ between players.
- Load order: last pack wins per key; the UI shows conflicts.
- A pack cannot add gameplay content or change IDs.
- A "vanilla" pack is always available as a fallback.
- Server-enforced resource packs are possible for competitive fairness, but not required for co-op.

### Resource-pack loader v1 (2026-12-03)

`core_city::resource_pack` implements the presentation half of D-006 as a data-only loader: it discovers pack directories, validates each manifest, resolves override files, and computes which pack wins each logical key. It is engine-agnostic and never touches Godot, save files, or the server.

**Manifest.** Each pack directory contains exactly one `resource_pack.json`. Unknown fields are rejected.

```json
{
  "format_version": 1,
  "id": "copper:ui",
  "version": "0.1.0",
  "namespace": "copper",
  "name": "Copper UI",
  "overrides": {
    "ui/icon_roof": "textures/roof.png",
    "audio/click": "audio/click.ogg"
  }
}
```

- `id` uses the existing mod-ID grammar (`mymod` or `mymod:pack`); `namespace` must be the bare namespace before the `:`.
- `version` is semver-like and compared exactly.
- `overrides` maps a logical presentation key (`ui/icon_roof`) to a pack-relative asset path. It must be non-empty and at most 2,048 entries.
- Duplicate JSON object keys are rejected rather than silently collapsed.
- Keys are not content IDs and cannot add gameplay content.

**Discovery.** `discover_resource_packs(dir)` reads child directories in sorted path order (files and other non-directories are skipped) and requires every child directory to contain `resource_pack.json`. Each override value is resolved relative to the pack root and must name an existing regular file. Absolute paths, `.`/`..`, empty components, and symlinks that canonicalize outside the pack root are rejected. The result is sorted by pack ID.

**Precedence.** `resolve_resource_stack(&[ResourcePack])` sorts packs by ID (input order is irrelevant) and rejects duplicate IDs. When several packs supply the same logical key, the last pack in ID order wins:

- `effective: BTreeMap<String, AssetSource>` — winner per key.
- `winners: BTreeMap<String, Vec<String>>` — every supplier per key, sorted by pack ID, for conflict display.

**Stable codes.**

| Code | Meaning |
|---|---|
| `resource.io` | Filesystem failure, or a root path that is not a directory |
| `resource.directory_missing` | Packs root does not exist |
| `resource.manifest_missing` | A pack directory has no `resource_pack.json` |
| `resource.invalid_manifest` | Malformed JSON, unknown field, bad ID/version/namespace/name, empty or oversized overrides |
| `resource.duplicate_id` | Two packs share an ID |
| `resource.asset_missing` | An override names a missing or non-file asset |
| `resource.asset_unsafe` | An override is absolute, traverses, or escapes the pack root |

**Non-goals.** v1 does not apply overrides at runtime, decode or validate image/audio/font formats, load shaders or localization, use `res://` paths, generate meshes, hash packs, publish a server manifest, or wire into Godot. Runtime application and a mod-manager UI remain follow-up work.

### 6.0 Godot application (2026-12-04)

`godot/resource_packs.gd` applies the same manifest contract as `core_city::resource_pack` in the shell:

- `load_stack(paths)` reads each `resource_pack.json`, sorts packs by ID, rejects duplicate IDs, and resolves overrides last-in-ID-order. Input order never changes the result.
- Paths must stay under `res://` and may not contain `:`, `\`, absolute prefixes, or `.`/`..` components.
- `resolve(key)` loads the winning texture; a declared key whose asset is absent, unloadable, or unknown gets a deterministic generated checker placeholder and reports `missing=true`. Missing assets never abort the stack.
- Fixtures use `.tres` textures so a clean checkout needs no import cache.
- `godot/resource_preview.tscn` prints `RESOURCE_APPLY status=ok packs=2 keys=3 effective=2 missing=1`, `RESOURCE_APPLY_KEYS keys=icon:build,icon:road`, and `RESOURCE_APPLY_A11Y status=ok checks=4`; `scripts/smoke_resource_apply.sh` runs it twice, requires each marker once, and diffs the runs (`RESOURCE_APPLY_SMOKE status=ok runs=2 markers=3`).

**Copy / Export TSV (2026-12-22).** The same preview hosts a read-only pack list with focusable **Copy** and **Export TSV** actions plus a polite bounded status line. The export is one row per loaded pack in the active sort order (Default is the loader's ID order) and is independent of the order roots were passed, list selection, and scroll. The localized 12-column header and summary cover ID, name, version, namespace, source, root, declared overrides, winning keys, missing winners, readable override bytes, enabled state, and a reason (missing assets or a rejected tile document). Absent or unreadable values render `— [Missing: <reason>]` instead of a fabricated value. Cells escape tabs, carriage returns, newlines, and backslashes; the file uses LF endings and a trailing newline. Copy records the exact text and reports the clipboard honestly (the injectable seam is the headless hook); Export writes atomically through a `.tmp` sibling plus rename to `user://exports/resource_packs.tsv` (injectable directory, 1,024-row / 1 MiB caps, explicit empty/oversize/IO refusals). Nothing here writes a pack, changes the loaded stack, or touches a settings file. `godot/resource_packs_export_smoke.tscn` prints `RESOURCE_PACKS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1`, and `scripts/smoke_resource_packs_export.sh` runs it twice under isolated data directories and requires identical markers.

This is presentation only: it does not add content IDs, change gameplay, or write saves. Shader, audio, font, and scene overrides remain out of scope.

The preview scene also hosts a keyboard-focusable resource-pack list. A focusable **Sort** row cycles five session-only modes: **Default** keeps the loader's ID order (unchanged behavior), **Name** compares the display name case-insensitively, **Source** compares the namespace, and **Files** / **Size** compare the declared override count and the summed existing asset bytes descending. Every mode ends on pack ID then name, so equal primary keys never depend on input order. The read-only list, Copy, and Export all render the active order, and the Sort row, list, and Copy/Export actions form one focus ring (Tab wraps, Up/Down move between stops, Left/Right cycles the sort, Enter/Space/A activates). Nothing is written; the mode resets when the scene reloads. `godot/resource_packs_sort_smoke.tscn` prints `RESOURCE_PACKS_SORT status=ok checks=<n> default=1 name=1 source=1 files=1 size=1 cycle=1 tie=1 display=1 focus=1 i18n=1 readonly=1`; `scripts/smoke_resource_packs_sort.sh` runs it headless.

### 6.1 World-scene application (2026-12-04)

The 3D world client (`godot/mp_world_client.tscn`) accepts an opt-in `--resource-packs <dir>` argument (a `res://` path or a filesystem path inside the Godot project). It discovers each immediate child pack directory in sorted order, calls `resource_packs.gd::load_stack`, and applies the effective map to real scene surfaces: `world/road_albedo` sets the road `MultiMesh` material albedo and `world/building_albedo` sets the building `MultiMesh` material albedo. Undeclared keys leave the existing material untouched; a declared key whose asset is missing gets the loader's deterministic checker texture with a magenta tint, so a broken pack is visibly a placeholder and is counted as `missing`. The scene prints exactly one `RESOURCE_WORLD status=ok packs=N keys=N applied=N missing=N` marker, where the counts come from the effective map. Overrides are presentation-only: they do not change server state, command/frame counts, or the road/building checksums. `scripts/smoke_resource_world.sh` runs the scene twice against a two-pack fixture (one valid road override, one missing building asset), asserts `applied=1 missing=1`, diffs the marker, and pins the unchanged server, road, and building checksums.

### 6.2 Language packs

Language packs are a separate, lightweight mod type. They add or override translations without gameplay code.

```json
{
  "id": "example:german_extra",
  "type": "language_pack",
  "locale": "de",
  "version": 1,
  "namespace": "example.german_extra",
  "strings": {
    "ui.extra.hint": "Zusätzlicher Hinweis",
    "building.workshop.name": "Werkstatt"
  }
}
```

- Client-side; each player can use a different language.
- Keys are namespaced; missing keys fall back to English, then to the key itself.
- Base-game overrides require `"override": true` and are listed in the manifest.
- Language packs are versioned and hashed in the server manifest when they affect modded content keys.
- Community translations can be distributed as language packs without forking the game.
- See [[16 - Localization]].

### 6.3 Voxel tile overrides (2026-12-12)

A resource pack can override an editor palette tile with the logical presentation key `voxel/tiles`:

```json
"overrides": { "voxel/tiles": "tiles.json" }
```

`tiles.json` is a data-only document (`format_version: 1`, `tiles` array) keyed by palette material id `1..5`. Each entry uses one of the closed `pattern` set (`solid`, `checker`, `noise`, `bricks`, `planks`) or a deterministic `rows`/`cells` hex spec, always with an RGB base colour. Entries may also carry optional material fields: `roughness` (finite `0.0..=1.0`, default `1.0`) and `emissive` (`{color: [r, g, b], energy: 0.0..=8.0}`, default no emission); invalid fields reject that entry with `voxel.tile_invalid_roughness` or `voxel.tile_invalid_emissive` without changing tile pixels. The loader validates the document and every entry, keeps the procedural tile for a rejected entry, and exposes `tile_overrides()` / `tile_status()`; the editor and world content reload apply it at startup and through `refresh_resource_packs()`. No binary assets, shader code, or gameplay content are involved. Shape, limits, stable codes, and the marker are in [[17 - Materials and Structure]] §10.1.

### 6.4 In-game hot reload (2026-12-12)

`godot/content_hot_reload.gd` reloads the configured resource-pack stack, its
`voxel/tiles` document, and the language packs without restarting the game.
The pause menu exposes **Reload content packs**; `--hot-reload` polls the same
files once a second for developers. The pack root comes from
`--resource-packs <dir>` or `user://packs.cfg` `[packs] dir=...`; with no pack
root the action still reloads `user://languages`, so a string-only edit works
on its own. Run `godot --path godot res://world_placement.tscn --
--resource-packs <dir> --hot-reload` for the developer watcher.

**Staged, atomic apply.** A reload builds a new `ResourcePacks` instance and a
`LanguagePacks.load_all` scan, then validates the stack, the tile document
(document-level errors such as `resource.tile_io`/`resource.tile_invalid`, and
per-entry `voxel.tile_*` rejections), the language packs (a skipped file or a
`font_valid: false` pack), and the pack-id identity. Nothing live changes until
every check passes. A failure returns `ok=false`, one stable `code`, and a
bounded `reasons` list; the pause panel shows one toast plus those reasons and
the previous stack, atlas, strings, and HUD stay active. The reload never
writes a save and never advances the simulated clock.

**Identity safety (D-034).** The reloader binds the pack-id set the world was
opened with. A reload that removes a bound pack reports `content_pack_missing`,
adds a pack to a base-only world `content_identity_unexpected`, and swaps the
set `content_pack_mismatch`; all three are the existing identity codes and the
attempt changes nothing. A version/tile/string edit **inside** the same pack-id
set is presentation-only and applies normally. This local binding mirrors the
D-034 save rule for presentation packs; the bridge continues to own content
pack checksums.

**Live surfaces.** `WorldI18n` re-reads the language directory and the HUD is
re-rendered, so a changed string is visible without a scene reload. World nodes
opt into tile updates by joining the `voxel_chunk` group with a `ShaderMaterial`
whose `atlas` parameter is the shared `Texture2DArray`; one pass updates every
visible chunk material and no geometry is rebuilt. The editor keeps its
existing `refresh_resource_packs()` path for its real voxel chunks.

**Contract.** `PACK_HOT_RELOAD status=ok checks=<n> tiles=1 strings=1 atomic=1
identity=1 remesh=1 noclockskip=1` (`scripts/smoke_pack_hot_reload.sh`) proves a
tile-only apply to a visible chunk with exactly one remesh, a string change
reaching the HUD, a malformed manifest / missing tile document / bad font /
malformed language pack leaving everything unchanged, an identity refusal, and
an unchanged simulated tick. The dirty-world confirmation states that the
reload does not save; the action is two presses when the world has unsaved
changes.

### 6.5 UI theme documents

A resource pack can override a small allowlist of `UiTheme` design tokens
(docs/13 §7.1) with the logical presentation key `ui/theme`:

```json
"overrides": { "ui/theme": "ui_theme.json" }
```

`ui_theme.json` is data only: colors, no code, no fonts, no spacing or
styleboxes. Fonts stay in language packs (`pack_fonts.gd`).

```json
{
  "format_version": 1,
  "colors": {
    "accent": "#d0662b",
    "surface": [0.10, 0.13, 0.17]
  }
}
```

**Allowlist.** The schema's `allowed_colors` list, each a `UiTheme` palette
key:

| Token | Role |
|---|---|
| `accent` | Focus, selection, primary fills, large text |
| `accent_hover` | Primary hover |
| `accent_pressed` | Primary pressed |
| `on_accent` | Text/icons on an accent fill |
| `surface` | Default card / panel fill |
| `border` | Hairline borders and separators |

A color is either `#RRGGBB` hex (exactly six hex digits) or an array of 3
(`[r, g, b]`) or 4 (`[r, g, b, a]`) numbers in `0..1`; the schema carries the
exact prefix, digit count, component counts, and range.

**Validation (`godot/pack_theme.gd`).** Every rule comes from one shared
machine-readable schema, `godot/ui_theme_schema.json` (read by the runtime as
`res://ui_theme_schema.json`): the token allowlist, the allowed and required
fields, `format_version`, the 16 KiB size cap, the hex and array shapes, and
the 200-character diagnostic bound. The content CLI embeds the same file, so
the runtime and the offline validator cannot drift apart. The document must be
a JSON object of at most the schema's size cap with only `format_version` and
`colors`; `format_version` must be the schema's integer version; `colors` must
be a non-empty object of at most one entry per allowlisted token. Unknown
fields or tokens, wrong types, invalid hex, and out-of-range components are
rejected. A rejected document reports a stable `pack_theme.invalid` /
`pack_theme.too_large` / `pack_theme.io` code with a one-line diagnostic
bounded by the schema, and contributes no colors. Failure is all-or-nothing:
one invalid document rejects the whole theme layer rather than applying a
partial theme. A missing or malformed schema fails closed and rejects every
document.

**Build-time validation (`townsmith-content theme`).** The content CLI applies
the same rules offline, before a pack ships:

```bash
cargo run -q -p townsmith-content -- theme <packs-root>
cargo run -q -p townsmith-content -- theme <packs-root> --json
```

`<packs-root>` is a resource-pack root (child directories with
`resource_pack.json`). The command discovers packs with
`core_city::resource_pack`, reads every declared `ui/theme` document in pack-ID
order, and validates it exactly like the runtime from the same embedded schema:
size cap, `format_version`, the token allowlist, hex or 3/4-number arrays,
bounded diagnostics. It prints `THEME_CHECK status=ok packs=N documents=N tokens=N`, or
`THEME_CHECK status=error code=pack_theme.* pack=<id> document=<path>
message=<one line>` and exits 1. Pack discovery failures keep their
`resource.*` code and exit 2. `--json` emits
`{status, packs, documents, tokens, records: [{pack, document, tokens, names}]}`
on success and `{status: "error", code, pack, document, message}` for a rejected
document (or `{status: "error", code, message}` for a discovery failure).
There is no second allowlist: `crates/content_cli/src/theme.rs` embeds
`godot/ui_theme_schema.json` with `include_str!`, and both the runtime smoke and
the Rust tests drive a renamed-token fixture schema
(`godot/tests/resource_packs/ui_theme_schema/`) through their validators.

**Precedence.** `resource_packs.gd` loads the stack, sorts packs by ID, and
merges every `ui/theme` document token by token. A later pack overrides an
earlier one; every pack sits above the base `UiTheme` palette, and the base
dark/light token set stays below all packs. Missing documents are skipped, and
input order to `load_stack` never changes the result.

**Live application.** `UiTheme.apply_pack_theme(colors)` validates the merged
layer again (colors only, all-or-nothing) and merges it into the existing root
Theme; `UiTheme.clear_pack_theme()` restores the base. The root Theme instance
is never swapped (a no-op load/refresh does nothing at all), so layers that
captured it - such as pack fonts - can restore it later. `pack_colors()` /
`has_pack_colors()` expose the active layer, and `palette_for()` layers it over
either base mode. The content hot-reload path treats an invalid `ui/theme`
document as a failed reload (the active theme, tiles, strings, and clock stay
unchanged) and calls the theme hook after a successful apply. Pack themes are
presentation-only: no content ID, save, simulation value, or checksum changes.

Headless evidence: `GODOT=/path/to/godot ./scripts/smoke_pack_theme.sh` runs
`godot/pack_theme_smoke.tscn` twice under isolated XDG directories and requires
identical markers:

```text
PACK_THEME status=ok checks=<n> valid=1 merge=1 invalid=1 base=1 unload=1 deterministic=1
PACK_THEME_LAYER tokens=<n> checksum=<16 hex>
```

The fixtures under `godot/tests/resource_packs/pack_theme/` cover a valid theme
(`alpha`), a second pack that wins per token (`zeta`), and rejected unknown-key,
bad-hex, wrong-type, and out-of-range documents; the scene also pins the base
theme with no pack, restoration after unload, and repeat determinism.


## 7. Scripting and security

### Tiers

| Tier | Mechanism | Trust | Use case |
|---|---|---|---|
| **1. Declarative** | JSON content definitions | Safe | Materials, buildings, recipes, ages, policies |
| **2. Sandboxed** | Lua or WASM with a capability API | Untrusted | Custom behavior, events, UI hooks, complex recipes |
| **3. Native** | GDExtension / native library | Trusted only | Performance-critical or deeply integrated mods; single-player or self-hosted |

**v1 recommendation:** Tier 1 + Tier 2. Ship data-first modding first, then a sandboxed scripting layer. Native mods are supported only as an explicit "trusted" opt-in and are never auto-downloaded.

The proposed host surface is frozen as a specification in `crates/core_city/src/mod_abi.rs` ([[10 - Decisions|D-046]]): five calls (`log`, `get_tick`, `read_definition`, `emit_event`, `rng_next`), no ambient capabilities, explicit byte budgets, and a host-seeded RNG so replay stays deterministic. `mod_sandbox` still allows **zero** imports until a runtime lands with the same opt-in posture as D-044.

### Why sandboxed scripting?

- Full modding requires behavior: a mod may add a job that reacts to pollution, a policy that changes tax revenue, or a machine with custom logic.
- Native code in mods is a security and stability risk, especially in multiplayer.
- WASM (via `wasmtime`) gives language-agnostic, sandboxed execution with explicit imports and memory limits. Lua is easier for non-programmers and has a long modding tradition.

**Proposed:** support **Lua** for accessibility, with a capability-based API, and evaluate **WASM** for performance-sensitive or language-agnostic mods. Do not ship both in v1 unless the spike shows a clear need. See Q-033.

### Capability model

A mod declares permissions in `mod.json`:

```json
"permissions": [
  "content.register",
  "events.city_tick",
  "events.building_placed",
  "query.buildings",
  "ui.panel"
]
```

- No filesystem access.
- No network access.
- No native code loading.
- CPU and memory budgets per tick.
- Deterministic RNG provided by the game, seeded per mod and per save.
- Server-side execution for simulation-affecting scripts; client-side scripts are presentation-only.

### Script API sketch

```lua
-- example: a policy that reduces pollution from industry
function on_city_tick(ctx)
  for building in ctx.buildings.with_tag("industry") do
    building.pollution = building.pollution * 0.95
  end
end

function on_building_placed(ctx, building)
  if building.has_tag("smelter") then
    ctx.notify("A smelter is online. The air will notice.")
  end
end
```

- Events: `city_tick`, `day_started`, `building_placed`, `building_removed`, `citizen_spawned`, `recipe_completed`, `policy_changed`, `save_loaded`.
- Queries: buildings, citizens, resources, lots, roads.
- Commands: modify stats, add/remove resources, spawn effects, register UI panels.
- The API is **read-mostly** by default; writes require explicit capabilities.

## 8. API versioning and compatibility

- **`api_version`** is an integer. Breaking changes bump it; additive changes do not.
- **Game version** is semver. Mods declare a compatible range.
- **Deprecation policy:** at least one minor release of warning before removal; the mod manager flags deprecated APIs.
- **Save compatibility:** saves store the content manifest (mod IDs, versions, hashes). On load:
  - Missing content fails closed (D-034); the opt-in read-only inspector (D-035) preserves unknown IDs without writing.
  - Changed content fails on the identity gate. D-036 adds an explicit prior-checksum opt-in; D-037 adds explicit ID migrations. Unmapped or removed IDs fail the load; nothing is substituted or deleted.
  - Never silently delete a player's building.
- **Mod updates:** the mod manager shows changelogs and compatibility; a server can pin versions.
- **API stability:** document every public type and event; keep internal APIs private; publish a migration guide per API bump.

## 9. Multiplayer

See [[05 - Multiplayer]] for the network model.

- **Content mods must match** between client and server (IDs, versions, hashes).
- **Resource packs may differ** between clients.
- The server publishes a **manifest**; the client checks before joining.
- The server can **allowlist** mods and refuse unknown ones.
- **Auto-download** is a later feature (Steam Workshop or server bundle); v1 is manual install with a manifest check.
- **Scripts run on the server** for simulation; client-side scripts are UI/presentation only.
- **Determinism:** server authority means clients do not need to reproduce mod logic exactly; they receive results. This avoids most desync classes.

## 10. Distribution

| Channel | Use |
|---|---|
| `mods/` folder | Local development and manual installs |
| Zip package | Sharing outside a platform |
| Steam Workshop | Primary distribution if the game ships on Steam |
| mod.io | Cross-platform alternative; evaluate later |
| Server bundle | A server can host its required mods for download |

- A **mod manager UI** lists installed mods, versions, dependencies, load order, conflicts, and errors.
- **One-click install** from Workshop/mod.io later.
- **No paid mods** in v1. Donations/links are allowed; a marketplace is out of scope.
- **Licensing:** mods remain the property of their authors; the game grants a distribution license for Workshop content; document this clearly.

## 11. Tools and documentation

- **JSON schemas** for every content type, published with the game and in the docs.
- **Validator CLI:** checks manifests, schemas, cross-references, and blueprint integrity.
- **Mod template:** a minimal working mod with a material, a building, a recipe, and a script.
- **Blueprint inspector:** view voxel counts, rooms, props, cost, dependencies, and errors.
- **Content browser:** browse all registered content, including mods, with IDs and sources.
- **In-game mod manager:** enable/disable, load order, conflicts, update checks.
- **Documentation site:** getting started, API reference, examples, migration guides.
- **Sample mods:** a data-only mod, a scripted policy mod, and a resource pack.

## 12. Example mod: Copper Age

A complete example that exercises the system:

1. **Material:** `example:copper_roof` (new roof material, industrial age).
2. **Prop:** `example:copper_smelter` (a machine with a 3×3 footprint, 2 job slots, 5 kW demand).
3. **Recipe:** `example:smelt_copper` (10 copper ore + 2 workers + 5 kW → 4 copper ingots).
4. **Building:** `blueprints/copper_smelter.tsbp` (a small industrial shed with the smelter, storage, and a chimney).
5. **Tech node:** `example:copper_working` (unlocked in the Industrial age; requires `base:metallurgy`).
6. **Policy script (optional):** `scripts/main.lua` (reduces smelter pollution at the cost of output).
7. **Resource pack (optional):** a cleaner UI theme.

If this mod works without touching core code, the modding system is doing its job.

## 13. Open questions

- **Q-033:** Lua, WASM, or both for behavior modding?
- **Q-034:** Steam Workshop, mod.io, or both? Is Steam a launch requirement?
- **Q-035:** How much of the simulation API should mods access? Read-only stats vs full writes?
- **Q-036:** Should servers auto-download required mods to clients?
- **Q-037:** Are native (GDExtension) mods allowed at all, or only sandboxed scripts?
- **Q-038:** Do resource packs need shader support, or only textures/sounds/UI?
- **Q-039:** How are modded blueprints shared? Bundled with the mod, or published separately?
- **Q-072:** How moddable is worldgen (biomes, features, resources), and can mods replace the generator?

See [[09 - Open Questions]] and [[10 - Decisions]].
