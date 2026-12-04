---
title: Phase 7 Modding Plan
project: Townsmith
status: active
updated: 2026-12-04
tags:
  - townsmith
  - modding
  - roadmap
  - content
---

# 91 — Phase 7 Modding Plan

> [!abstract] What this note is
> Phase 7 — Modding and resource packs — is **partial**. The content package, library, registry, deterministic loader, validator CLI, Copper Age example pack, core merge/conflict application, resource-pack loader, and content CI gate exist. A read-only mod-manager panel consumes a JSON payload now; it is not yet fed by the bridge and has no enable/disable or reorder controls. Content-document application to a live world, schema extension, migration fixtures, and the script sandbox do not exist. This note is the dependency order for closing that gap. It does not replace [[06 - Modding and Resource Packs]], [[08 - Roadmap]] §3, or the ADRs in [[10 - Decisions]].

Related: [[06 - Modding and Resource Packs]], [[08 - Roadmap]], [[09 - Open Questions]], [[10 - Decisions]], [[87 - Save Schema Freeze]], [[89 - Phase 6 Exit Summary]].

## 1. Status

| Item | State |
|---|---|
| Implementation | **Partial.** Package format, content-addressed library, registry parser/modes, dependency provider, deterministic loader core, core merge/conflict application, resource-pack loader, and validator CLI exist. A read-only mod-manager panel renders a JSON payload; the merge is not wired into a live world, the panel is not fed by the bridge, and no enable/disable or reorder UI ships. |
| Accepted decisions | D-006 (data-first namespaced content, 2026-12-03), D-027 `.tsbp` v1, D-034 content identity, D-035 (missing-pack inspection, 2026-12-03), D-042 registry modes, D-043 save freeze. D-036/D-037 (compatibility and content-ID migration) and D-044 (WASM sandbox) remain **Proposed** with explicit gates. |
| Open questions | Q-033 (Lua vs WASM vs both) has a **proposed** D-044 answer; Q-035 (simulation API surface), Q-036 (auto-download), Q-037 (native mods), and Q-038 (shader support) remain open. |
| Exit evidence | Two of four [[08 - Roadmap]] criteria are met: the Copper Age example pack (#645) and a server rejecting mismatched content (D-034/D-035). A texture/UI pack application and the mod-manager surface are still missing. |

The Phase 7 foundation now merges pack registries in core (`merge_packs`), but deliberately does not apply them to a live world. A pack can be discovered, ordered, validated, and merged, while the world still runs on the built-in registry. That boundary keeps the server authoritative and the save schema frozen while the startup wiring and UI are built.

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
| Validator CLI `townsmith-content check/list` | `crates/content_cli` | Merged |
| Core merge/conflict application | `crates/core_city/src/content_merge.rs` (#649) | Merged; not applied to a world |
| Resource-pack loader (core) | `crates/core_city/src/resource_pack.rs` (#648) | Merged; no Godot application |
| Content CI gate | `.github/workflows/ci.yml` `Content validation` (#650) | Merged |

The loader core is engine-agnostic: manifest parsing (`mod.json` or one `*.mod.json`), sorted discovery, Kahn ordering with stable ties, `id@version` pins, and `content.*` codes for missing/ambiguous manifests, duplicates, missing or version-mismatched dependencies, and cycles. It does not apply content to a world; `content_merge` merges registries in core only.

## 3. Implementation slices

Six slices, in dependency order. Each lands as its own worktree/PR with docs.

| # | Slice | Depends on | Test level | Exit evidence |
|---|---|---|---|---|
| 1 | Validator CLI (`townsmith-content check` / `list`) | loader core | Unit + golden JSON | **Done.** `CONTENT_CHECK status=ok packs=N order=...` on a fixture tree; deterministic error report on a broken tree |
| 2 | Copper Age example pack | validator | Golden | **Done (scoped).** `content/mods/copper-age` adds 3 materials, 3 props, and 2 rooms; recipes/buildings/tech need the schema extension in slice 3 |
| 3 | D-036/D-037 review, then compatibility + content-ID migration | ADR review | Unit | **Reviewed, deferred.** Both stay Proposed until a pack is live and migration fixtures exist |
| 4 | Resource-pack loader and load order | 1, 3 | Unit + Godot smoke | **Core done (#648).** A pack replaces a texture/UI asset without changing gameplay or the world checksum; missing pack yields a readable placeholder — Godot application remains |
| 5 | Mod-manager UI | 1, 4 | Godot smoke + a11y | **Read-only shell done (2026-12-04).** Pack list in resolved order, readable error per pack, no `!key!` fallback, screen-reader names. Enable/disable, reordering, and the bridge feed remain |
| 6 | Script sandbox implementation | Q-033 accepted (proposed D-044) | Unit + fault corpus | Untrusted script runs under a fuel budget with no filesystem/network; deterministic host calls; mismatched script hash rejected |

> [!note] Slice 2 fixture
> [[06 - Modding and Resource Packs#Copper Age demo pack|The Copper Age demo pack]] (`content/mods/copper-age/`) is the first slice-2 fixture. It covers the material, room, and prop kinds the v1 schemas validate today. Recipe, building, and tech-node kinds are still unsupported, so slice 2's exit evidence remains open.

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

1. Land the loader core (#634) and the Phase 7 plan (this note).
2. Add the validator CLI and a fault corpus.
3. Build the Copper Age example pack and its golden.
4. Review D-006, D-035, D-036, and D-037; accept or reject each before implementing fields.
5. Resolve Q-033 via D-044, then schedule the sandbox slice.

## 8. Mod manager panel (read-only, 2026-12-04)

`godot/mod_manager.gd` + `godot/mod_manager.tscn` render one payload and nothing else. The panel is a stand-in consumer for the future bridge read; it does not discover packs, validate dependencies, change order, or touch a save. Reuse the deterministic fixture and smoke in `godot/tests/mod_manager/` and `scripts/smoke_mod_manager.sh`.

**Payload contract.** The bridge `content_packs_json` read will return the same shape; the panel currently reads it from `--mods-json PATH` (absolute, or a `res://` path resolved with `ProjectSettings.globalize_path`).

```json
{"format_version":1,
 "order":["copper:age","example:copper_age"],
 "packs":[{"id":"copper:age","version":"0.1.0","namespace":"copper",
           "requires":[],"provides":["copper:demo"],
           "path":"content/mods/copper-age"}],
 "errors":[]}
```

- `order` is authoritative. The list renders exactly that sequence; it never iterates `packs` for display order. A pack absent from `order` is hidden and reported as a structural error.
- A pack may carry `status` (`ok`/`error`) and `message`. Top-level `errors` entries and per-pack `status:error` messages are shown in the read-only error section.
- `format_version` must be `1`. A malformed or unsupported payload prints `MOD_MANAGER status=failed` and exits non-zero in `--smoke`.

**Read-only rule.** There are no enable/disable toggles, no reorder controls, and no writes. The server owns load order and pack selection; the footer states this. The only action is a read-only reload of the same JSON file. Keyboard/gamepad focus is display-only: Up/Down steps packs in `order` with wrap, Left/Right walks the focus ring (`list`, `errors`, `reload`), Enter activates, Escape returns to the pack list.

**Smoke contract.** `scripts/smoke_mod_manager.sh` runs the two-pack fixture twice plus the error and empty fixtures headless. Each marker must appear exactly once per run:

```text
MOD_MANAGER status=ok packs=2 order=copper:age,example:copper_age errors=0
MOD_MANAGER_A11Y status=ok checks=<n>
MOD_MANAGER_EMPTY status=ok
```

The error fixture prints `MOD_MANAGER status=ok packs=1 order=example:copper_age errors=1`. The two-pack runs also diff every `MOD_MANAGER*` line, proving the order, counts, focus model, and screen-reader labels are deterministic. No `!key!` fallback is allowed; the panel is English-only developer text until the shared localization slice covers it.

**Later bridge wiring.** `content_packs_json` replaces the JSON file read and keeps the same `format_version`/`order`/`packs`/`errors` contract. Enable/disable and reordering remain out of scope: the server order is the only order a client sees.
