# First-run demo world

This tiny deterministic BUVX region is generated locally from procedural geometry; it contains no Berlin map extracts or other third-party data. The checked-in `.buvx`, `region_index.json`, and `attribution.json` let the game start offline before the user has imported licensed source datasets.

Recreate the fixture from the repository root with:

```sh
python3 tools/geodata/create_demo_world.py
```

The generator uses the same `write_region` function as the offline geodata importer. The demo demonstrates the BUVX v1 runtime contract; it is not representative Berlin content or a performance benchmark.
