# Engine, CI, and runtime verification baseline

## Engine and project settings

- Project minimum: Godot 4.6 (`config/features`); CI checks Godot 4.6.3 and 4.7.2.
- Rendering: Compatibility renderer for desktop, mobile, and web.
- Physics: Jolt Physics explicitly selected; fixed physics tick and FPS cap are both 60.
- Import: ETC2/ASTC and desktop S3TC/BPTC import formats enabled; GPU texture compression and its device cache disabled.
- Rendering budget: 3D MSAA off; directional and positional shadow maps capped at 512.
- The menu, world, and player scenes use built-in controls/meshes/materials. They require no downloaded art, datasets, GPU compute, or display server for import and logic tests.

These are target-oriented starting values, not measured performance results. A 60 FPS cap does not guarantee 60 FPS. Profile representative populated worlds on the target iGPU before making a performance claim or changing visual budgets.

## Custom Godot + Voxel Tools module

`scripts/build_godot_voxel.sh` clones Godot and Zylann's Voxel Tools into the ignored `.godot-custom-build/` directory, builds a Linux editor and `template_release` with `voxel_gpu=no`, checks that `VoxelTerrain` is registered, then performs a headless project import. Core voxel meshing/collision remains available; optional Voxel Tools GPU compute features are disabled for this Compatibility/no-GPU target. Defaults are pinned in the script to Godot `4.7.2-stable` and Voxel Tools commit `44ef4bf1e9914fed7c02b5577c494ff11342d2d2`; both can be overridden with `GODOT_ENGINE_REF` and `GODOT_VOXEL_REF`.

Prerequisites: Linux, Git, Python 3, SCons, a C++ compiler, and Godot's Linux build dependencies (including X11, OpenGL, audio, input, and udev development headers). Keep `JOBS=2` on memory-constrained machines; the optimized release template defaults to `GODOT_TEMPLATE_LTO=none` because GCC full-LTO linking exceeded the memory budget in a 3.8 GiB headless runner. LTO can be enabled on a larger build machine with `GODOT_TEMPLATE_LTO=auto`. The script does not install packages or download world data.

```sh
python3 -m pip install --user scons
JOBS=2 ./scripts/build_godot_voxel.sh
```

## CI checks

`.github/workflows/godot-ci.yml` runs:

1. GDScript syntax/style checks with `gdformat` and `gdlint`.
2. Standard-library Python geodata and procedural-demo fixture tests (no GDAL or data downloads).
3. GdUnit4 v6.2.3 on Godot 4.6.3 and 4.7.2.
4. Official matching Linux x86_64 release templates, the maintained embedded-PCK preset, and normal main-scene plus exported-demo smoke launches from a clean install directory with isolated `user://` storage on both engine versions.
5. A pinned custom-engine editor/release-template build, clean headless project import, playable-world smoke test, GdUnit4 run with the custom module enabled, and release-export smoke using its module-enabled template.

The engine job builds outside Git, removes `.godot`, performs a clean import, and runs tests with GdUnit4's `--ignoreHeadlessMode`; no GPU or X server is required. Standard release templates disable the unsafe `--script` path override, so the exported binary enters smoke mode with the ordinary user argument `-- --buvx-export-smoke`; the normal main scene starts the bundled Node runner. The preset's `include_filter` explicitly packages `assets/demo_world/regions/*.buvx`, since Godot does not discover this raw extension as a resource. `scripts/smoke_test_demo_entry.gd` wraps the same runner for editor/custom-engine `--script` tests. Run [`50686393557`](https://github.com/AndrexTheDev/Berlin-Underground-Voxel-Edition/actions/runs/50686393557) completed successfully across official Godot 4.6.3/4.7.2 and the module-enabled custom engine, including embedded-PCK export and clean-install demo smoke. Automated visual captures were uploaded but remain uninspected. The smoke verifies packaged resources and world startup without relying on the source checkout, but does not replace desktop input/UX testing.

## Runtime test coverage

- `ProjectSetupTest.gd` checks renderer selection, Jolt, FPS/physics rate, GPU-independent texture import, shadow budgets, main-menu/world/player scene resources, and the world light.
- `InputActionsTest.gd` checks documented physical-key/mouse bindings, idempotent registration, and the driver's cursor-recapture decision predicate; it does not emulate real display-server cursor capture.
- `VoxelRegionDataTest.gd` checks BUVX header/payload decoding, CRC-32, material bounds, and byte addressing.
- `VoxelWorldDataTest.gd` checks the bundled index/region, world-origin coordinate mapping, unsafe paths, bounds, and duplicate coordinates.
- `VoxelRegionTest.gd` checks mesh/collision creation, safe spawn search, edit application, vertical growth limits, and horizontal bounds.
- `VoxelWorldRuntimeTest.gd` checks world startup, safe spawn, a live voxel edit, save/reload, and preserving corrupt saves while disabling further edits.
- `VoxelEditStoreTest.gd` checks versioned save round-trips, world identity, coordinate bounds, and refusing writes outside `user://`.
- The offline importer tests validate generated BUVX files, static GTFS sidecars, and attribution using fixtures; they do not validate real licensed data or target-device performance.

For local GDScript lint, install `gdtoolkit==4.5.0` and run `gdformat --check src tests && gdlint src tests`. To run GdUnit4 directly, install its MIT plugin under `addons/gdUnit4/` and run its `runtest.sh` with `GODOT_BIN` set to the editor binary.
