# Save compatibility goldens

These fixtures pin the world-save formats the server must keep loading. They are
tiny, deterministic, and committed so a schema change has to update them on
purpose.

| File | Shape |
|---|---|
| `v1_base_only.json` | Current outer v1, required stores only |
| `legacy_world_v1.json` | Older v1 document without the optional stores |
| `v1_optional_stores.json` | v1 with placements, construction, players, settlements |
| `migration_v1_min.json` | Current v1 writer minus the `settlements` store (older optional-store shape) |
| `v3_content_pack.json` | Outer v3 with a live example content identity |
| `negative_future_version.json` | Outer v99; must fail closed without a backup downgrade |
| `negative_malformed.json` | Truncated JSON; must fail closed and leave the file untouched |

`crates/server/tests/save_golden.rs` loads each file, asserts the pinned
checksum/content identity; `crates/server/tests/save_migration.rs` loads the
older-shape fixture, proves the missing store defaults empty, and pins the
byte-stable re-save, re-saves in memory byte-identically, then writes and
reloads through `save_to`/`load_from` and checks there is no `.tmp`/`.bak`
residue. `docs/75 - Save Load Stress.md` §7.4 records the contract.

## Regenerate

Only after an intentional, reviewed schema change:

```bash
cargo test -p townsmith-server --test save_golden regenerate_save_goldens -- --ignored --nocapture
```

Bake the printed checksums into `GOLDENS`, then run:

```bash
./scripts/check_save_goldens.sh
```

Expect `SAVE_GOLDEN files=4 roundtrip=4 status=ok`.
