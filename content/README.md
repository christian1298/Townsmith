# Townsmith content data (v1 draft)

This directory holds the first data-first content contracts from
[[06 - Modding and Resource Packs]] (D-006, proposed). The runtime registry,
filesystem loading (`ContentPack::from_dir`) is implemented; packaging, Workshop, scripts, save integration are **not implemented yet**; these files are
a validated starting point for that work.

## Layout

```text
content/
  schema/
    material.schema.json   # draft 2020-12
    room.schema.json
    prop.schema.json
  base/
    materials.json         # base: materials, draft balances
    rooms.json             # base: room types
    props.json             # base: props and allowed rooms
  mods/
    example.mod.json       # example authoring manifest, draft
    example/
      mod.json             # loader v1 manifest
      materials.json       # example: pack materials (3)
      rooms.json           # example: pack rooms (2)
      props.json           # example: pack props (3)
    copper-age.mod.json    # Copper Age authoring manifest, draft
    copper-age/
      mod.json             # loader v1 manifest
      materials.json       # copper: pack materials (3)
      rooms.json           # copper: pack rooms (2)
      props.json           # copper: pack props (3)
      recipes.json         # copper: pack recipes (1)
      buildings.json       # copper: pack buildings (1)
      tech.json            # copper: pack tech nodes (1)
      README.md
```

## Validate

```bash
./scripts/check_content_schema.py
./scripts/check_content_schema.py --json
./scripts/check_content_schema.py --self-test
```

The validator checks namespaced IDs, required fields/types, duplicate IDs,
schema file presence, and prop -> room references. The final line is
`CONTENT_SCHEMA files=4 entries=41 status=ok`. `--json` emits one deterministic
compact single-line JSON report (see [[06 - Modding and Resource Packs]] for
keys, bounds, and exit codes). It covers the material, room,
and prop documents; pack recipe, building, and tech documents are validated by
`townsmith-content validate`.

The loader checks pack discovery and load order separately:

```bash
cargo run -q -p townsmith-content -- check content/mods
cargo run -q -p townsmith-content -- list content/mods
```

## Rules

- IDs are `namespace:path`; the base game uses `base:`.
- `format_version` is `1` for this contract.
- `name_key` is a localization key, not display text.
- `draft: true` marks placeholder balance values. Do not treat them as tuned
  campaign numbers.
- Mods add content; they do not edit these files. Scripting and override rules
  stay in [[06 - Modding and Resource Packs]].

## Example mod

`examples/mod/tutorial_town/` is a data-only clean-install example. It is kept
outside `content/mods` so it never changes the shipped pack order. Validate it
with:

```bash
./scripts/check_example_mod.sh
```

Expect `MOD_EXAMPLE status=ok entries=3 pack=tutorial:town`.
