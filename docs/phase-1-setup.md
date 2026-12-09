# Phase 1 — Godot project and GPU-free CI

## Baseline

- Project minimum: Godot 4.6 (`config/features`); CI checks Godot 4.6.3 and 4.7.2.
- Rendering: Compatibility renderer for desktop, mobile, and web.
- Physics: Jolt Physics explicitly selected; fixed physics tick and FPS cap are both 60.
- Import: ETC2/ASTC and desktop S3TC/BPTC import formats enabled; GPU texture compression and its device cache disabled.
- Rendering budget: 3D MSAA off; directional and positional shadow maps capped at 512; one orthogonal sun in the bootstrap scene.
- Scene: built-in meshes/materials only. It contains no downloaded assets and needs no GPU for import or logic tests.

These are target-oriented starting values, not measured performance results. A 60 FPS cap does not guarantee 60 FPS. Profile the populated world with Godot's Frame Profiler on the target iGPU before making performance claims or changing visual budgets.

## Custom Godot + Voxel Tools module

`scripts/build_godot_voxel.sh` clones Godot and Zylann's Voxel Tools into the ignored `.godot-custom-build/` directory, builds a Linux editor and `template_release` with `voxel_gpu=no`, checks that `VoxelTerrain` is registered, then performs a headless project import. Core voxel meshing/collision remains available; optional Voxel Tools GPU compute features are disabled for this Compatibility/no-GPU target. Defaults are pinned in the script to Godot `4.7.2-stable` and Voxel Tools commit `44ef4bf1e9914fed7c02b5577c494ff11342d2d2`; both can be overridden with `GODOT_ENGINE_REF` and `GODOT_VOXEL_REF`.

Prerequisites: Linux, Git, Python 3, SCons, a C++ compiler, and Godot's Linux build dependencies (including X11, OpenGL, audio, input, and udev development headers). Keep `JOBS=2` on memory-constrained machines; the script does not install packages or download any world data.

Example:

```sh
python3 -m pip install --user scons
JOBS=2 ./scripts/build_godot_voxel.sh
```

The engine build is intentionally separate from the quick unit-test job: compiling the full Godot editor is substantially heavier than validating Phase 1 settings. The module smoke test is run by the build script after compilation.

## Headless CI tests

`.github/workflows/godot-ci.yml` runs three `ubuntu-latest` jobs: the standard-library Python geodata fixture suite (no GDAL/data downloads), the `godot-gdunit-labs/gdUnit4-action` matrix (pinned action commit, GdUnit4 `v6.2.3`, Godot 4.6.3 and 4.7.2), and a custom-engine build job. The latter compiles the pinned Godot + Voxel Tools editor and release template, removes `.godot`, performs a clean headless import, then runs GdUnit4 with that custom editor. GdUnit4 v6 receives `--ignoreHeadlessMode`; no GPU or X server is required.

`ProjectSetupTest.gd` checks renderer selection, Jolt, FPS/physics rate, GPU-independent texture import, shadow budgets, and the main scene. `VoxelRegionDataTest.gd` tests the Phase 2 BUVX reader's checksummed payload decoding and addressing. These tests do not claim to validate the optional Voxel Tools module; `verify_voxel_module.gd` is the corresponding custom-build smoke check.
