# Copper Age demo pack

A self-contained, data-only content pack that exercises the v1 pack manifest,
the deterministic loader, and all six content documents (materials, props,
rooms, recipes, buildings, tech). It is a demo fixture: not installed by
default, and its numbers are illustrative rather than campaign balance.

## Layout

```text
content/mods/
  copper-age.mod.json   # authoring manifest (name, description, content paths)
  copper-age/
    mod.json            # loader v1 manifest (id, version, namespace, provides)
    materials.json      # 3 materials
    rooms.json          # 2 rooms
    props.json          # 3 props
    recipes.json        # 1 recipe
    buildings.json      # 1 building
    tech.json           # 1 tech node
    README.md
```

Two manifests exist because the current v1 tools read different schemas:

- `copper-age.mod.json` is the authoring/`ModManifest` shape validated by
  `scripts/check_content_schema.py`. It carries the display name, description,
  game-version range, and the paths to its content documents. Its content map
  only knows the material, room, and prop documents.
- `copper-age/mod.json` is the reduced loader v1 shape validated by
  `townsmith-content`. It carries the pack ID, version, namespace, and
  `provides` entries used for discovery and load ordering.

Unifying the two schemas is Phase 7 work; this pack ships one of each so both
toolchains can validate their half today.

## Content

| Kind | ID | Notes |
|---|---|---|
| Material | `copper:copper_ore` | Raw ore; `other`, 2600 kg/m³, 0.06 per litre |
| Material | `copper:copper_ingot` | Smelted metal; `metal`, 8960 kg/m³, 0.30 per litre |
| Material | `copper:patinated_copper_roof` | Roof finish; `metal`, 8960 kg/m³, 0.34 per litre |
| Room | `copper:smelter_floor` | Work room, at least 30 m², requires the `smelter` tag |
| Room | `copper:ingot_store` | Storage room, at least 8 m², requires the `shelf` tag |
| Prop | `copper:smelting_furnace` | 2.0 × 2.0 m, 2.4 m high, 800; only in `copper:smelter_floor` |
| Prop | `copper:casting_bench` | 0.8 × 1.2 m, 0.9 m high, 240; only in `copper:smelter_floor` |
| Prop | `copper:patinated_roof_vent` | 0.6 × 0.6 m, 0.8 m high, 90; not room-bound |
| Recipe | `copper:smelt_copper_ingot` | 4 `copper:copper_ore` → 1 `copper:copper_ingot`, 45 s |
| Building | `copper:smelter_house` | 3 × 4 cells, 1 story, both rooms; 40 ingot + 16 patinated roof |
| Tech | `copper:copper_smelting` | Cost 1200, no prerequisites, unlocks `copper:smelter_house` |

The v1 recipe document has no station or room field, so
`copper:smelt_copper_ingot` is associated with `copper:smelter_floor` by
convention, and the smelter house provides that room. The v1
material/room/prop schemas have no material-slot field, so the copper
materials are linked to props and rooms only through `name_key`/`tags`
(`copper`, `patinated_copper`). Every recipe input/output, building room and
material, and tech unlock points at an ID defined in this same pack, so
`townsmith-content validate` resolves them without base content.

## Validate

From the repository root:

```bash
cargo run -q -p townsmith-content -- check content/mods
cargo run -q -p townsmith-content -- validate content/mods
cargo run -q -p townsmith-content -- list content/mods
./scripts/check_content_schema.py
```

`check` should print `CONTENT_CHECK status=ok packs=2 order=copper:age,example:copper_age`
(the example pack is a sibling fixture), and `list` should include
`CONTENT_PACK id=copper:age version=0.1.0 namespace=copper ... provides=copper:demo,copper:metals`.

`validate` prints
`CONTENT_VALIDATE status=ok packs=2 definitions=19 materials=6 props=6 rooms=4 recipes=1 buildings=1 tech=1 errors=0`.

`townsmith-content` treats its argument as a *mods root*, not as one pack, so
`check content/mods/copper-age` succeeds with `packs=0`. Use `content/mods` to
see and validate the pack itself.

`./scripts/check_content_schema.py` validates the authoring manifest, IDs,
numbers, and prop → room references for both packs. It covers the material,
room, and prop documents only; it should end with
`CONTENT_SCHEMA files=4 entries=41 status=ok`.
