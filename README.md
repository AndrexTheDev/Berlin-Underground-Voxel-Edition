# Voxel Open World Sandbox — Berlin/Brandenburg

Godot 4.6+ project scaffold for a modular voxel open-world sandbox. Work is being delivered phase by phase; this checkout contains **Phase 1** plus the first **Phase 2** geodata CLI: engine/project setup, a small built-in bootstrap scene, a custom Godot + Voxel Tools build script, offline OSM/DGM1/LoD2/GTFS processing, streamable BUVX regions, and headless CI. Voxel streaming and gameplay systems remain for later phases.

## Phase 1 at a glance

- `project.godot` explicitly selects `gl_compatibility` for desktop/mobile/web and Jolt Physics.
- FPS cap and physics tick rate are 60. The bootstrap scene has one orthogonal directional light and a simple dynamic test block.
- Texture compression import is configured for ETC2/ASTC and S3TC/BPTC, while GPU-assisted import is disabled.
- 3D MSAA is disabled; both directional and positional shadow budgets are capped at 512.
- `.github/workflows/godot-ci.yml` runs Python fixture tests, GdUnit4 v6.2.3 on Godot 4.6.3/4.7.2, and a pinned Godot + Voxel Tools compile/import/test job.
- `scripts/build_godot_voxel.sh` builds the custom module editor and Linux release template outside Git in `.godot-custom-build/`.
- `tools/geodata/import_regions.py` converts local source files into compressed, checksummed `.buvx` regions plus static GTFS sidecars and attribution manifests.

These settings establish a conservative iGPU baseline; they are **not** a benchmark or a guarantee of 60 FPS. The 60 FPS target must be checked in Godot's Frame Profiler after world systems and representative content exist.

## Repository map

- `scenes/` — Godot scenes; currently only the Phase 1 bootstrap scene.
- `src/` — modular runtime systems (reserved for core, world/voxel, gameplay, physics, entities, networking, and UI).
- `scripts/` — custom engine build and module smoke check.
- `tools/geodata/` — offline CLI importer and standard-library fixture tests.
- `src/world/voxel/` — BUVX binary reader used by Godot and tested with GdUnit4.
- `tests/unit/` — headless GdUnit4 project-configuration and region-format tests.
- `assets/procedural/` — future generated assets; no licensed third-party content is bundled.
- `data/raw/` and `data/generated/` — ignored locations for future source datasets and processed regions. Large geodata is not committed.
- `docs/phase-1-setup.md` — build and CI details.
- `THIRD_PARTY_NOTICES.md` — component and tool sources, licenses, and pins for Phases 1–2.

## Build the custom Godot + Voxel Tools editor

Requires Linux, Git, Python 3.10+, SCons, a C++ compiler, and Godot's Linux build dependencies. The build script defaults to two compiler jobs to fit memory-limited machines.

```sh
python3 -m pip install --user scons
JOBS=2 ./scripts/build_godot_voxel.sh
```

The script fetches Godot `4.7.2-stable` and a pinned MIT-licensed `Zylann/godot_voxel` commit, builds the editor plus `template_release` with optional Voxel Tools GPU compute disabled, verifies `VoxelTerrain`, and imports this project headlessly. To try another compatible revision, set `GODOT_ENGINE_REF` and/or `GODOT_VOXEL_REF`. All fetched source/build output remains in the ignored `.godot-custom-build/` folder.

## Tests

CI runs the Python geodata fixture tests, the GdUnit4 matrix on Godot 4.6.3 and 4.7.2, and a job that compiles the pinned custom Godot + Voxel Tools editor/release template, performs a clean headless import, then runs GdUnit4 against that custom editor. GdUnit4 v6.2.3 receives `--ignoreHeadlessMode` in headless mode. Locally, run `python3 -m unittest discover -s tools/geodata/tests -v`; to use GdUnit4 directly, install its MIT plugin under `addons/gdUnit4/` and run its `runtest.sh` with `GODOT_BIN` set to the custom editor binary.

## Phase 2 geodata CLI

The importer only reads files already present on disk; it does not download data or use GTFS-RT. Supply a compact AOI in EPSG:25833 (UTM 33N), local source archives, and a fresh output directory. GDAL/OGR command-line tools are required only for raw PBF, GeoTIFF, or GML inputs; normalized EPSG:25833 GeoJSON and XYZ fixtures work with Python's standard library alone.

```sh
python3 tools/geodata/import_regions.py \
  --osm data/raw/brandenburg-latest.osm.pbf \
  --bounds XMIN,YMIN,XMAX,YMAX \
  --dgm-berlin data/raw/berlin_dgm1.zip \
  --dgm-brandenburg data/raw/brandenburg_dgm1.zip \
  --lod2-berlin data/raw/berlin_lod2.zip \
  --lod2-brandenburg data/raw/brandenburg_lod2.zip \
  --lod2-layer buildings \
  --gtfs data/raw/vbb_static.zip \
  --output data/generated/region-set
```

Outputs are `.buvx` chunks under `regions/`, regional static timetable sidecars under `transit/`, plus `region_index.json` and `attribution.json`. See `docs/phase-2-geodata.md` for the BUVX layout, licenses, supported geometry and current simplifications. No OSM, DGM1, LoD2, or GTFS data is bundled in Git.
