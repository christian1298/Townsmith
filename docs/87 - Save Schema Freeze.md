---
title: Save Schema Freeze
project: Townsmith
status: accepted
updated: 2026-12-26
tags:
  - townsmith
  - persistence
  - multiplayer
  - planning
---

# 87 — Save Schema Freeze

> This document freezes the Phase 6 server save schema for the fields shipped by the D-038 voxel-edit, D-040 journal/rollback, and D-033 settlement work. It records what "frozen" means, which fields are covered, and how a change is made. It does not change an accepted ADR; the freeze itself is accepted as D-043 (2026-12-02).

## Outer v3 live-pack envelope (2026-12-04)

D-045 (accepted) reserves outer **v3** for a server world with one live content pack: a top-level `content { pack_id, pack_version, documents_checksum }`. Base-only servers keep writing outer **v1** byte-identically; outer **v2** remains the bridge content envelope and the server still rejects it. v3 loads only when the configured pack matches all three fields (`save.content_missing`, `save.content_mismatch`, `save.content_identity_missing`). The freeze below still applies to v1.

## 1. Scope and non-goals

"Frozen" means:

- Existing field names, types, and meanings do not change inside a schema version.
- New data is additive and optional: a reader that predates the field must still load the save, and an old save must load into a new server.
- An unknown future **outer** version fails closed; there is no downgrade and no silent rewrite.

Non-goals:

- This is not a promise that every field is permanent. A breaking change is allowed through a new outer version and a new ADR.
- It does not freeze the hash-only journal file format or the `.tsbp` package format; those have their own documents.
- It does not freeze process state (sessions, locks, vote state, audit rings, rollback epochs, boundary rings).

## 2. Version envelope

`ServerSave.format_version` is `1` (`SERVER_SAVE_FORMAT_VERSION`). The server writes and accepts v1 only. An outer `format_version` of `2` or higher is rejected with `save.unsupported_version`, even when a valid `.bak` exists; load never falls back from a future version.

The bridge's portable D-034 envelope is separate: a base-only bridge save stays outer v1 and is byte-identical, while a save made with one live content pack writes outer v2 plus a top-level `content` identity. The **server** save remains identity-free, so the server load matrix is:

| Outer version | Server `from_save_json` / `load_from` |
|---|---|
| `1` | accepted, validated |
| `2` | `save.unsupported_version` (bridge/content envelope only) |
| `3+` | `save.unsupported_version`, fail closed, no `.bak` downgrade |
| missing | `save.invalid_json` |

A future server schema bump requires:

1. a new ADR that states the migration and the old-version window;
2. a golden migration fixture and a `save_version_matrix` row for both directions;
3. keeping the previous reader available for at least one release.

## 3. Frozen fields

| Area | Field(s) | Rules |
|---|---|---|
| Core | `format_version`, `seed`, `tick`, `population`, `employed`, `buildings`, `paused` | Required, scalar, no renaming. `paused` is additive for older readers. |
| Economy | `economy` | Optional object; missing means the default economy. |
| Roads | `roads` | Optional; missing means no roads. |
| Placements | `placements` | Optional; each record keeps `id`, `blueprint_id`, `blueprint_hash`, `bounds_m`, `center`, `rotation_deg`, `footprint_m`, `foundation_m`, `material_cost`, `resident_capacity`, `job_slots`, optional `solid_voxels`, optional `structure`, optional `blueprint_ref`. |
| Construction | `construction` | Optional; a missing site list is treated as empty. |
| Players | `players` | Optional address book; stable `PlayerId` values are per save. |
| Settlements | `settlements` | Optional store; ownership, membership, roles, and tax rate are additive and versioned by the store's own `format_version`. |
| Industry | `industry` | Optional `IndustryStore` (workshop sites and recipes); omitted when the world has no industry store. Present values validate their own seed (`save.seed_mismatch`, field `industry`) and store invariants (`save.invalid_industry`). |
| Placement edits | `placement_edits` | Optional array, skipped when empty. Each entry carries `version`, `placement_id`, `blueprint_hash`, `edit_revision`, and parallel `edits`/`revisions` arrays. Excluded from the world checksum. |
| Journal | operator sidecar | **Not saved.** `next_seq`, entries, segments, snapshots, and the boundary ring are process/operator state. |
| Rollback | `rollback_epoch` | **Not saved.** In-memory only; restored sessions keep it, a reload starts at 0. |
| Chat / audit / votes | session state | **Not saved.** Chat is replayable from the journal; audit and vote rings are process state. |

### Placement edit shape

- `placement_edits` must be a JSON array when present; any other shape is `save.invalid_placement_edits` (not `save.invalid_json`).
- An absent or empty log is omitted on save and does not move the world checksum.
- Revisions start at `1`, never decrease, step by `0` or `1`, and the last revision equals `edit_revision`.
- `revisions.len() == edits.len()`; the placement must exist and the hash must match the placement record.
- A malformed document loaded from a file is reported at the file boundary as `save.corrupt` wrapping the inner `invalid saved placement edits` reason; `from_save_json` returns `save.invalid_placement_edits` directly.

## 4. Compatibility rules

- **Additive optional fields only** in v1: `#[serde(default)]` plus `skip_serializing_if` so legacy saves stay byte-identical.
- **Unknown top-level and optional-store fields are ignored on load and stripped on re-save** for forward compatibility; only the nested `content` identity is strict (`deny_unknown_fields`, `save.invalid_json`). The older-shape fixture `benchmarks/saves/migration_v1_min.json` pins this behavior.
- **No field removal or renaming** without a version bump and ADR.
- **No semantic reuse**: a field name keeps its meaning for the life of the version.
- **Checksum inputs are explicit**: adding a field does not change the world checksum unless the ADR says so. The placement edit log is deliberately excluded; accepted edits move the tick, which is included.
- **Empty and absent are equivalent** for optional stores, but a present malformed store is an error, not an empty default.

## 5. Change process

1. Write an ADR with the field, the reason, the migration, and the rollback.
2. Add or update a golden fixture under the save tests.
3. Add a `save_version_matrix` or `placement_edit_matrix` row for accept, reject, and round-trip.
4. Run `cargo test -p townsmith-server` and the save/load stress harness.
5. Update this document and the affected ADRs in the same change.

See [[75 - Save Load Stress]], [[79 - Voxel Edit Sync]], [[82 - Journal and Rollback]], and [[10 - Decisions]].


### Write-size cap (2026-12-06)

The server write path rejects a serialized document above 256 MiB with `save.too_large` before touching the primary, `.bak`, or `.tmp`; the read path still accepts up to 512 MiB for older saves. The bridge has its own 64 MiB read/write cap and reports the same code. A ten-run `AUTOSAVE_HITCH` probe records median/max save time as evidence only.

## Numbered backups (2026-12-10)

`--save-rotate N` keeps `world.json.bak.1 … .N` beside the primary. The format is
unchanged: numbered files are byte-identical older generations and are **never**
loaded automatically. A load reads `world.json`, then `world.json.bak` only.

## Optional industry store (2026-12-26)

Wave 106 Task 1 (#1371) added the additive optional `ServerSave.industry: Option<core_city::industry::IndustryStore>` field (`#[serde(default, skip_serializing_if = "Option::is_none")]`). The existing core `IndustryStore` is preserved through the authoritative `set_workshop_recipe` command and normal save/load; a world with no industry store omits the key, so legacy and base-only saves stay byte-identical. A present store must match the world seed (`save.seed_mismatch` with field `industry`) and pass `IndustryStore::validate()` (`save.invalid_industry`). Outer `format_version` is unchanged at v1 (outer v2 remains the bridge content envelope; outer v3 remains the D-045 live-pack server envelope).

## Save migration check JSON (2026-12-21)

`./scripts/check_save_migration.sh` runs the older-shape migration test in
`crates/server/tests/save_migration.rs` against `benchmarks/saves/migration_v1_min.json`.
Default text output is unchanged: the cargo transcript, the
`SAVE_MIGRATION file=migration_v1_min.json migrated=1 roundtrip=1 status=ok`
marker, then `SAVE_MIGRATION_SMOKE status=ok`.

`--json` suppresses the transcript and prints exactly one compact object on
stdout:

```json
{"status":"ok","cases":1,"migrations":1,"failures":0}
```

`cases` is the test count from the cargo result line, `migrations` the sum of
`migrated=N` markers, and `failures` the failed test count. Failures keep the
same exit status as text mode and print
`{"status":"error","code":"<stable code>","message":"<bounded message>"}` with
one of `invalid_arguments`, `cargo_unavailable`, `save.corrupt`,
`save.unsupported_version`, or `migration_failed`. Messages strip ANSI escapes,
collapse whitespace, rewrite the repository root to `.`, and are capped at 512
characters.

Arguments are strict: only no arguments, `--json`, or `--self-test` are
accepted; `--json=VALUE`, duplicate flags, unknown flags, and positionals exit 2.
`--self-test` copies the committed fixtures into a temporary directory and
covers ok, unreadable input, an unknown future version, and a failed migration
assertion (plus unchanged text failures and strict flags), ending with
`SAVE_MIGRATION_JSON_SELFTEST cases=7 status=ok`. It reads the internal,
test-only `TOWNSMITH_SAVE_MIGRATION_FIXTURES` override instead of
`benchmarks/saves`, and never writes the repository.
