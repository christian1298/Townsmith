# Tutorial town example pack

A data-only example used to prove a clean-install mod load. It ships one
material, one room, and one prop:

- `tutorial:clay_brick` (`content/materials.json`)
- `tutorial:kiln_room` (`content/rooms.json`)
- `tutorial:kiln` (`content/props.json`, allowed only in `tutorial:kiln_room`)

The manifest is `examples/mod/tutorial_town/mod.json`. This example lives outside
the shipped `content/mods` tree so it never changes the base pack order. Copy the
whole `examples/mod/` root to a clean install to exercise discovery. There is no
script, download, or native code.

Validate:

```bash
./scripts/check_example_mod.sh
```

Expect `MOD_EXAMPLE status=ok entries=3 pack=tutorial:town` after the content
schema gate.
