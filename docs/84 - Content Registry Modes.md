---
title: Content Registry Modes
project: Townsmith
status: accepted
updated: 2026-12-22
tags:
  - townsmith
  - modding
  - multiplayer
  - server
  - content
---

# Content Registry Modes

> [!abstract] Proposal
> This document proposes how the authoritative server describes the content it will accept: base only, mods, resource packs, or a mix. It separates the active-ID list from an optional registry manifest with kinds and checksums, maps `.tsbp` dependencies onto that registry, and keeps every failure closed. It is a design for review, not an implemented feature.

Related: [[06 - Modding and Resource Packs]], [[28 - Blueprint Package]], [[42 - World Placement Bridge]], [[10 - Decisions]] D-006/D-027/D-034/D-035/D-036/D-037/D-042, [[09 - Open Questions]] Q-116/Q-117/Q-118/Q-127/Q-128.

> [!note] Parser landed (proposed)
> The pure manifest parser and validator now live in `crates/core_city/src/content_registry.rs`; tests run with `cargo test -p core_city`. The public API is:
>
> - `parse_content_registry_manifest(&str) -> Result<ContentRegistryManifest, ContentRegistryError>` (also `ContentRegistryManifest::parse` / `::validate`).
> - `ContentRegistryManifest::implicit_ids()`, `::select(&[&str])`, and `::provides(&str)`.
> - `ContentRegistryManifest::exact_entry(&str)` and `::provides_kind(&str, ContentRegistryKind)` for D-042 kind-aware dependency resolution.
> - `ContentRegistryManifest { format_version, ids }` and `ContentRegistryEntry { id, kind, namespace, checksum }` with `ContentRegistryKind::{Mod, ResourcePack}`.
> - `ContentRegistryError::code()` returning the stable `content.invalid_registry`, `content.unsupported_registry_version`, `content.unknown_id`, and `content.kind_mismatch` codes.
>
> The parser rejects unknown fields, `format_version` other than 1, explicit `base`, invalid IDs/namespaces, missing or non-canonical `blake3:<64 lowercase hex>` checksums, duplicate IDs/namespaces, and cross-kind claims. It enforces the §8 caps (256 entries, 1 MiB, 64-byte IDs).
>
> **Opt-in implementation landed.** The core parser and the server `--content-registry PATH` startup path exist; the default remains base-only and no save, protocol, or world checksum changes. `--check-content-registry` validates the same manifest/selection without starting a server. D-042 is **Accepted** (2026-11-30) and Q-127/Q-128 are answered Option A; multi-pack namespace merging policy remains.

## 1. Why now

The server already has a process-local active-content list:

- `--content-ids base[,mymod[,mymod:pack]]` sets `ServerWorld.active_content_ids`.
- The default is `["base"]`; IDs are trimmed, validated, sorted, and deduplicated.
- Placement loads each `.tsbp` with the active IDs and fails closed with `blueprint.missing_dependency`.
- The optional `--content-hash` pin checks the client's hello hash, not the package dependencies.

What is missing is the meaning of an ID. A mod and a resource pack can share a namespace, a pack can change its checksum without changing its ID, and the server cannot currently say "this ID is a resource pack, not a mod" or "this registry is the reviewed set." The bridge and server also need one rule for `MissingMod` versus `MissingResourcePack` so a package does not become placeable because a required pack was listed as a mod.

## 2. Scope

### In scope for v1

- Define the registry as a set of entries: `{ id, kind, namespace, checksum }`, where `kind` is `mod` or `resource_pack` and `base` is implicit.
- Keep `--content-ids` as the short form for base plus a list of IDs.
- Add an optional `--content-registry PATH` manifest for explicit kinds/checksums.
- Validate the manifest at startup, before the listener binds.
- Match `.tsbp` `mods` against `kind=mod` and `resource_packs` against `kind=resource_pack`; exact ID or namespace matching follows the existing rule.
- Fail closed on unknown IDs, kind mismatches, duplicate/ambiguous IDs, malformed manifests, and checksum mismatches.
- Keep the registry process configuration, not save data or protocol state.

### Out of scope

- Upload/fetch, Workshop publishing, or auto-download.
- Multiple simultaneously active *content packs* in the D-034 sense; one pack still owns the merged registry.
- Client-side resource-pack rendering; the server only decides what content a package may require.
- Registry hot reload, remote registry URLs, signatures, or a trust store.
- Changing the outer save format or the D-034 `content` identity object.

## 3. Registry model

```text
ContentRegistry {
  format_version: 1,
  ids: [
    { id: "mymod",       kind: "mod",           namespace: "mymod",       checksum: "blake3:..." },
    { id: "mymod:pack",  kind: "resource_pack", namespace: "mymod:pack",  checksum: "blake3:..." }
  ]
}
```

Rules:

- `base` is always present and never listed; listing it is `content.kind_mismatch` or a duplicate error.
- `id` is the canonical registry key, lowercase, namespaced where the content format requires it. `namespace` is the matching alias; it may equal `id`.
- IDs and namespaces are unique across the whole registry, including across kinds. A mod and a pack may not claim the same ID or namespace; that is `content.kind_mismatch` or `content.duplicate_id`.
- `checksum` is a `blake3:<64 lowercase hex>` content hash. It is required in the manifest form and absent in `--content-ids` short form.
- The order in the manifest is not significant; the server sorts by `(kind, id)` and deduplicates before use.
- The active registry checksum is a deterministic hash over the normalized entries, not over the file bytes.

## 4. CLI and startup

### Short form

```text
townsmith-server --content-ids base,mymod,mymod:pack
```

- `base` is optional and implied.
- Each token is treated as an ID with unknown kind; matching is by ID/namespace against the package dependency kind.
- This remains backwards compatible with #386.
- Resource packs are allowed as IDs, but the server cannot verify their kind or checksum; that is the documented short-form limitation.

### Manifest form

```text
townsmith-server --content-registry /abs/content-registry.json
```

- `--content-registry` may be used alone or with `--content-ids`:
  - alone selects every non-base manifest ID plus implicit `base`;
  - with `--content-ids`, the short form is a requested subset of the manifest catalog (`manifest.select(requested)`), including namespace aliases and explicit `base`.
- The file is read before the listener binds, bounded to 1 MiB; a missing/unreadable file is `content.registry_io`.
- `format_version` must be `1`; any other value is `content.unsupported_registry_version`.
- An empty `ids` array is valid and means base-only.
- The selected IDs replace `ServerWorld.active_content_ids`; placement then resolves `.tsbp` dependencies against them.
- Startup prints one stable line:

```text
SERVER_CONTENT_REGISTRY status=ok path=<path> ids=<n> selected=<n> checksum=<16hex>
```

or

```text
SERVER_CONTENT_REGISTRY status=error code=<stable> error=<message>
```

and exits 2 before binding. A successful registry application is followed by the existing `SERVER_CONTENT status=ok ids=...` line. The checksum is FNV-1a over sorted selected IDs plus each manifest entry's kind, namespace, and checksum; `base` is implicit, and file bytes/path are excluded.

### Check mode (non-binding)

```text
townsmith-server --check-content-registry --content-registry /abs/content-registry.json [--content-ids IDS]
```

- Validates exactly the `--content-registry` / `--content-ids` combination the listen path would apply, then exits **0**.
- Prints the same two lines as startup, in the same order:

```text
SERVER_CONTENT_REGISTRY status=ok path=<path> ids=<n> selected=<n> checksum=<16hex>
SERVER_CONTENT status=ok ids=<comma-separated>
```

- On failure it prints `SERVER_CONTENT_REGISTRY status=error code=<stable> error=<message>` to stderr and exits **2**. A missing `--content-registry` is `content.registry_required`.
- `--check-content-registry ... --json` replaces the two human lines on stdout with one deterministic single-line JSON object: `status`, `path`, `ids` (manifest count), `selected`, `checksum` (16 hex), and `active_ids` (ordered array). On failure the human error marker remains on stderr and stdout carries one bounded error object (`status`, `code`, `message`, detail capped at 512 characters), including missing-argument usage errors, still exiting 2. `--listen`, `--once`, and `--save` stay ignored with `--json`.
- It does **not** activate content, bind a socket, load a save, create a world, or write a save. `--listen`, `--once`, and `--save` are ignored, so an operator or CI job can validate one argument set and then reuse it to start the server.
- It is a dry run, so it has no effect on placement or protocol state; the manifest is still read once and bounded to 1 MiB.

### Content hash pin

`--content-hash` remains an independent client hello pin. It is not derived automatically from the registry, because the pin is a deployment decision and may cover client-only assets. A future convenience flag may derive it, but it must be explicit.

## 5. Dependency mapping

A `.tsbp` package may declare:

```text
dependencies {
  mods: ["mymod", "other:addon"],
  resource_packs: ["mymod:pack"]
}
```

Mapping:

| Requirement | Registry entry required | Missing code |
|---|---|---|
| `mods: ["mymod"]` | `kind=mod`, `id=mymod` or `namespace=mymod` | `MissingMod` |
| `mods: ["mymod:addon"]` | `kind=mod`, exact ID or namespace | `MissingMod` |
| `resource_packs: ["mymod:pack"]` | `kind=resource_pack`, exact ID or namespace | `MissingResourcePack` |

- An entry with the right ID but the wrong kind does **not** satisfy the requirement. It produces the requirement's missing code plus `content.kind_mismatch` detail.
- Base content is implicit; a package with no `dependencies` is valid in every mode.
- The existing bridge and server `blueprint.missing_dependency` payload stays; it gains `missing_kinds` and `registry_checksum` in the manifest mode.
- Placement rejects before metadata/idempotency/policy/age/terrain/overlap/charge/mutation, as it does today.

> [!note] Placement wiring landed (2026-12-01)
> `ServerWorld::apply_place_blueprint` in `crates/server/src/world.rs` now resolves a package with the registry when one is installed.
>
> - Installed registry: `load_tsbp_with_dependency_provider_issues` is called with a closure mapping `DependencyKind::Mod` to `ContentRegistryKind::Mod` and `DependencyKind::ResourcePack` to `ContentRegistryKind::ResourcePack`, then `ContentRegistryManifest::provides_kind(active_id, kind)`. The provider is only consulted for an active id that already matched the requirement, so it never adds ids.
> - No registry: the legacy `load_tsbp_with_dependency_issues` call is unchanged, so base-only and `--content-ids` short-form servers keep the kind-agnostic rule (a declared mod matches any active id; a declared resource pack still fails closed).
> - Both paths keep the `blueprint.missing_dependency` code and the `blueprint package <hash> requires missing content: <id> (<reason>)` message; `missing_kinds` and `registry_checksum` remain unshipped design.
> - Rejection happens before any store, treasury, or policy mutation, and the registry stays process configuration excluded from the save and the world checksum.

> [!note] Implemented core lookup (2026-11-30)
> `crates/core_city/src/content_registry.rs` now implements the kind-aware rule above. Placement wiring landed on 2026-12-01 (see §5).
>
> - `ContentRegistryManifest::provides_kind(required, kind) -> bool` is true only when an entry of the required kind matches exactly, or when `required` is implicit `base`. A wrong-kind entry, unknown ID, empty token, or ambiguous hand-built duplicate returns `false`, so the check fails closed.
> - `ContentRegistryManifest::exact_entry(required) -> Result<Option<&ContentRegistryEntry>, ContentRegistryError>` resolves a requirement by exact canonical ID or exact explicit namespace after trimming. Unlike `provides`/`select`, a bare namespace does not resolve a child ID: `mymod` does not resolve `mymod:pack`. Those existing methods keep their shared-namespace behavior unchanged.
> - `base` has no entry and is neither a mod nor a pack, but it is always present, so it satisfies either requirement kind. This matches the existing `.tsbp` rule that drops a `base` dependency.
> - Placement now uses `provides_kind` when a registry is installed; the bridge still uses the existing kind-agnostic dependency check.

## 6. Errors and status

| Code | When | Exit |
|---|---|---|
| `content.invalid_registry` | Malformed JSON/schema, empty ID, invalid checksum, duplicate ID/namespace, unknown kind | 2 |
| `content.registry_io` | Manifest path missing/unreadable | 2 |
| `content.registry_required` | `--check-content-registry` was given without `--content-registry` | 2 |
| `content.unsupported_registry_version` | `format_version` is not 1 | 2 |
| `content.unknown_id` | `--content-ids` names an ID not in the manifest (manifest mode only) | 2 |
| `content.kind_mismatch` | Same ID/namespace used by both mod and pack, or a dependency resolves to the wrong kind | 2 at startup / placed rejection at runtime |
| `content.pin_mismatch` | `--content-hash` does not match the deployment pin or the registry-derived pin, when that check is enabled | 2 |
| `blueprint.missing_dependency` | A package requires a missing/wrong-kind ID at placement | placement rejection |

All codes are stable API names; messages are human-readable and may include the ID.

## 7. Compatibility

- D-034 content-bound saves keep their `content { pack_id, pack_checksum, registry_checksum }` object. The server registry is not written into the save and does not change outer v1/v2.
- D-035 read-only missing-pack inspection is unchanged; it never invents registry entries. The read-only world rejects journal rollback preview/apply with `content_read_only`, and heartbeat content identity reports `kind=read_only` (never `live`) while retaining the saved identity for diagnostics.
- D-036 prior-checksum compatibility and D-037 ID migrations apply before this registry check: a migrated ID must resolve in the active registry, and an unmapped ID still fails.
- Base-only servers and packages with no dependencies behave exactly as today.
- The short form alone keeps #386 semantics and output. The manifest form is additive and opt-in; both flags together treat the short form as a subset selector.
- A failed manifest load leaves the world untouched and exits before binding.
- The registry checksum is process-local; it is not part of `ServerWorld::checksum` or protocol goldens.

## 8. Security and limits

- The server never trusts a client-supplied registry, path, or checksum.
- The manifest is read once at startup; no hot reload in v1.
- Cap the manifest at 256 entries and 1 MiB; reject larger files.
- Reject control characters, path separators, absolute paths, `..`, and empty/oversized IDs (1–64 bytes, lowercase ASCII plus `:`, `_`, `-`).
- Duplicate detection is case-sensitive after lowercase normalization; no Unicode case folding.
- Checksum comparison is exact and constant-time where it is a secret-adjacent pin; IDs are not secrets.
- Logs include IDs and checksums, never file paths from packages.
- No auto-download, no fallback substitution, no "best effort" pack loading.

## 9. Non-goals

- A mod loader, script sandbox, or native-code policy.
- Multiple D-034 content packs active at once.
- Registry signatures or a public key infrastructure.
- Client UI for installing or repairing packs.
- Upload/fetch and quota policy (Q-107).
- Mod removal policy (Q-108) and per-player quotas (Q-109).

## 10. Test plan

Unit:

- Parse valid base-only, one-mod, one-pack, and mixed manifests; round-trip normalized checksum.
- Reject duplicate IDs/namespaces, base as an entry, invalid kinds, bad checksums, oversized files/IDs, control characters, and unsupported versions.
- Manifest alone selects every ID; both flags select a subset; unknown ID and kind mismatch in manifest mode; explicit `base`.

Integration:

- Server startup prints `SERVER_CONTENT_REGISTRY` then `SERVER_CONTENT`, and exits 2 on every error; `--content-ids` alone still prints only `SERVER_CONTENT`.
- `--check-content-registry` prints the same two lines and exits 0/2 without binding, loading, or creating a world; it ignores `--listen`, `--once`, and `--save` (covered by `crates/server/tests/content_registry_cli.rs`, including an occupied-port no-bind check). `--json` is pinned there for deterministic success output, unknown-id error output, missing-argument error output, and ignored listen flags.
- `crates/server/tests/content_registry_startup.rs` pins the real-binary startup matrix: missing/directory/unreadable/symlinked/space/relative manifest paths, the 256-entry and 1 MiB caps, duplicate/kind/version/empty/base cases, `--content-ids` subset and blank-token normalization, an occupied port that fails closed without binding or saving, and a bounded clean-startup line-order check. Permission and symlink cases are Unix-only and skip when running as root.
- `crates/server/tests/content_registry_consistency.rs` parses each fixture independently with `core_city` and compares the real `--check-content-registry` output exactly: ordered selected IDs, selected/manifest counts, and the docs/84 §4 checksum for one mod, one resource pack, a shared-namespace mix, and a 256-entry manifest with subset `--content-ids`. It also pins failure-code parity (unknown ID, duplicate, explicit `base`, unsupported version) between the core error code and the server marker, asserts no listener or save/`.tmp`/`.bak` artifacts, and requires byte-identical stdout across two runs.
- Malformed, missing, oversized, and unsupported-version manifests fail before binding and leave the world base-only.
- A package requiring a mod places when the mod is active; rejects with `MissingMod` when absent; rejects with `MissingResourcePack` when the ID exists only as a mod.
- Namespace matching (`mymod` vs `mymod:pack`) works for both kinds.
- Placement rejection leaves placement/construction/treasury checksums unchanged.
- Save/load and content-bound saves are unaffected.

Placement with a registry (`crates/server/src/world.rs` unit tests, package fixtures written with `save_tsbp_with_hash` and copied to `<library>/<hex[..2]>/<hex>.tsbp`):

- `placement_with_a_registry_accepts_a_resource_pack_dependency` — a declared pack resolves when the selected manifest marks the active id `resource_pack`.
- `placement_with_a_registry_accepts_a_mod_dependency_with_the_legacy_tuple` — a declared mod resolves, and the placement result tuple plus the full placement state equal the no-registry run.
- `placement_with_a_registry_rejects_a_wrong_kind_mod_dependency` — a pack entry does not satisfy `mods: ["mymod"]`; rejection is `blueprint.missing_dependency` with `mymod (missing mod)` and no state change.
- `placement_with_a_registry_rejects_a_wrong_kind_resource_pack_dependency` — a mod entry does not satisfy `resource_packs: ["mymod:pack"]`; rejection names `mymod:pack (missing resource pack)`.
- `placement_with_a_registry_keeps_the_missing_dependency_message_and_state` — the rejection tuple (code and message) is identical with and without a registry, the message equals the legacy `load_tsbp_with_dependency_issues` issue formatting, and the placement state is untouched.
- `placement_with_a_registry_rejects_an_active_id_absent_from_the_registry` — an active id with no manifest entry stays rejected, and the stored registry is filtered to the active ids.
- `placement_with_a_registry_rejects_an_ambiguous_hand_built_registry` — two entries claiming the same id make `provides_kind` fail closed.
- `placement_without_a_registry_keeps_the_legacy_kind_agnostic_rules` — the `None` path still accepts a declared mod from `--content-ids` and still fails closed for a declared pack.
- `active_content_registry_filters_to_the_active_ids` — entries `mymod`, `mymod:pack`, and `other` with active `base,mymod` store exactly `["mymod"]`.
- `active_content_registry_rejects_duplicates_kinds_and_bad_version_without_mutation` — duplicate id, duplicate namespace, cross-kind, version 2, explicit `base`, and malformed/missing checksum each return `content.invalid_registry` and leave the installed registry and placement state untouched.
- `active_content_registry_keeps_mod_and_pack_kinds_and_provides_kind_agrees` — both kinds are retained, the `provides_kind` truth table matches the dependency rule, and placement accepts a declared mod and a declared resource pack.
- `active_content_registry_absent_is_none_and_placement_is_legacy` — a world without a registry reports `None` and resolves a declared mod through the legacy short-form id list.
- `active_content_registry_is_process_only` — installing a registry leaves the world checksum unchanged, adds no save field, and a reloaded world has no registry and the same checksum.

Deterministic:

- Fixed manifest and package fixture; two runs produce the same registry checksum and the same rejection payload.
- Loopback hello with `--content-hash` still matches or rejects exactly as before.

> [!note] Malformed-manifest corpus
> `crates/core_city/src/content_registry_faults.rs` is a test-only module (registered in `lib.rs`) holding a deterministic corpus of 41 tests over 180+ input documents. It covers empty/whitespace/truncated/trailing JSON, duplicate object keys, unknown fields at depth, wrong top-level types and nulls, BOM/lone-surrogate/raw-control strings, every `format_version`/ID/namespace/kind/checksum fault, duplicate and cross-kind claims, the 256-entry and 1 MiB boundaries, and `select`/`provides` ordering and ambiguity. Every rejection asserts the stable code and fails on a panic; valid cases pin base-first sorted IDs and reproducible checksum/serialization output. Run with `cargo test -p core_city content_registry_faults`.

## 11. Open questions

| ID | Question | Recommendation |
|---|---|---|
| Q-127 | Can more than one content pack or resource pack be active at once, and how do their namespaces merge? | v1 keeps one D-034 pack plus an explicit registry of mods/packs; revisit if overlapping namespaces become common. |
| Q-128 | How is the registry distributed and trusted across server/client, and who signs it? | Start with an operator-supplied local file and exact checksums; add signatures only when a public server ecosystem exists. |

## 12. Review trigger

Accept before the first non-loopback server with a non-base registry, before a resource pack is allowed to satisfy a package dependency, or before the registry is distributed outside the operator's machine. Revisit when D-036/D-037 are accepted, when multiple active packs are proposed, or when a registry hot-reload/remote URL is requested.

## Proposed next step (Q-130)

D-056 (proposed) keeps the registry as process configuration: a content-pack rebind edits only the save identity, never `--content-registry` or `--content-ids`. After a rebind the operator must select the target pack ID in the registry so `.tsbp` dependency resolution keeps matching, and the registry checksum remains outside the save. See [[10 - Decisions]] D-056 and [[93 - Live Content and Save Identity]].


## Selected manifest installed (2026-11-30)

`ServerWorld` now keeps the selected `ContentRegistryManifest` as process configuration, filtered to the active content IDs; it is not saved or checksummed. Placement now resolves dependencies through the selected registry with kind matching (mod vs resource pack); without a registry the legacy kind-agnostic check is unchanged.

## Policy status (2026-12-02)

This section closes out Q-127 against implemented behavior. It adds no new rules to §1–§12.

- **Namespaced IDs are mandatory for non-base packs.** A pack manifest ID is either `namespace` or `namespace:pack` (`^[a-z0-9_]+(:[a-z0-9_]+)?$`), and every content ID in the pack must use the manifest's namespace (the part before the first `:`). `crates/core_city/src/manifest.rs` (`ModManifest::namespace`, `validate_id`) and `crates/core_city/src/pack.rs` (`ContentPack::from_json`, base-collision checks) enforce this.
- **`base` is implicit and unprefixed in the registry.** It is never listed as an entry, is always selected, and satisfies either dependency kind. Listing `base` as an ID or namespace is rejected with `content.invalid_registry` (`rejects_explicit_base`). Base's own content IDs keep their `base:` prefix; no non-base pack may claim the `base` namespace.
- **Duplicate IDs and duplicate namespaces are rejected across kinds.** `ContentRegistryManifest::validate` in `crates/core_city/src/content_registry.rs` rejects a same-kind duplicate as `content.invalid_registry` (`rejects_duplicate_id`, `rejects_duplicate_namespace`) and a cross-kind claim as `content.kind_mismatch` (`rejects_cross_kind_id_or_namespace_claim`, `select_rejects_cross_kind_namespace_ambiguity`). The same rules are pinned at server level by `active_content_registry_rejects_duplicates_kinds_and_bad_version_without_mutation`.
- **The registry is validated before the listener binds.** `crates/server/src/main.rs` applies `--content-registry` after any save load and before `--listen`, printing `SERVER_CONTENT_REGISTRY status=error` and exiting 2 on failure; `--check-content-registry` runs the same plan without binding. `crates/server/tests/content_registry_startup.rs` and `content_registry_consistency.rs` pin the startup matrix and failure-code parity.
- **The registry is process-local.** It is not written to the save, not part of `ServerWorld::checksum`, and does not change outer save v1/v2. `active_content_registry_is_process_only` asserts an unchanged world checksum, no new save field, and a reloaded world with no registry. See [[42 - World Placement Bridge]].
- **The D-034 envelope carries pack identity, not registry identity.** A content-bound save records only `content { pack_id, pack_checksum, registry_checksum }` for the one live pack; the server registry and its checksum stay deployment configuration outside the save. See [[06 - Modding and Resource Packs]] and [[42 - World Placement Bridge]] §3.1.
- **Multi-pack merging is explicitly out of scope for v1.** One D-034 content pack plus an explicit registry of additional mods/packs is the only supported shape (Q-127 Option A). Overlapping namespaces are rejected rather than merged; ordered multi-pack identity needs a new ADR.

Implemented public error codes in `ContentRegistryError::code()` are exactly `content.invalid_registry`, `content.unsupported_registry_version`, `content.unknown_id`, and `content.kind_mismatch`. The server additionally emits `content.registry_io` and `content.registry_required`. `content.pin_mismatch` and `content.cli_conflict` remain design-listed in D-042 and §6 with no code path in the current tree.

Verification: `TMPDIR=/media/Y/tmp cargo test -q -p core_city content_registry` → **67 passed, 0 failed** (2026-12-02).
