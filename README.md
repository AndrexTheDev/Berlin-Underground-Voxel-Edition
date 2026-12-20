# Berlin Underground Voxel Edition

Godot 4.6+ project for a Berlin/Brandenburg voxel sandbox, delivered in verifiable milestones. The current checkout contains the M1 world slice, M2 gameplay, and an initial M3 entity/vehicle vertical slice: a synthetic BUVX demo, local voxel and gameplay saves, inventory/crafting, mining/placement, a day/night clock, a scheduled resident NPC with a bounded street patrol, save-safe courtyard/backroom transitions plus a separately identified, physically walkable kiosk interior in the generated region, and a drivable demo vehicle with bounded per-world entity persistence. Imported worlds now build a bounded multi-region voxel-column patrol patch—up to 37×37 cells across indexed adjacent regions—around a dry connected spawn surface, pin its required regions, and rebuild the route after committed voxel edits; unsafe or disconnected routes fall back to idle. The earlier GitHub Actions run for the initial navigation implementation (`8b59563`) passed both headless world smoke tests, GdUnit4 on Godot 4.6.3 and 4.7.2, formatting/lint, and geodata tests ([run details](https://github.com/AndrexTheDev/Berlin-Underground-Voxel-Edition/actions/runs/48906695157)); the current multi-region implementation, including the two-region route/edit/seam-crossing smoke, passed the full GitHub Actions run on this branch ([run 49134099560](https://github.com/AndrexTheDev/Berlin-Underground-Voxel-Edition/actions/runs/49134099560)). A separate one-off Linux/X11 release export with an external PCK was verified, including a temporary exported-world smoke scene that loaded the BUVX world. A maintained Linux/x86_64 release preset and isolated exported-demo smoke pipeline are implemented. The first CI attempt (run `50672379758`, commit `62d9be1`) stayed in the export/clean-install step for about 96 minutes in both official Godot jobs and was manually canceled; its log archive returned EOF. A bounded rerun (`50683135342`, commit `9881623`) confirmed import, release export, and normal-scene startup, but the temporary 1200-frame guard stopped the demo smoke before its success marker. The next run (`50683757443`, commit `f6d3753`) removed that guard; the demo stage then timed out after 3 minutes with no output in either official template. Source inspection showed that release-template `--script` execution depends on `OVERRIDE_PATH_ENABLED`, which the standard release templates disable. The clean-install smoke now enters through the normal main scene using `-- --buvx-export-smoke`, with a Node runner and an editor/custom-engine `SceneTree` wrapper. Run `50685049843` confirmed the runtime flag was recognized but exposed a tree-setup timing error when adding the runner; insertion is now deferred. Run `50685896880` confirmed the runner starts, then failed because the raw `r0_0.buvx` region was absent from the embedded PCK. The preset now explicitly includes `assets/demo_world/regions/*.buvx` through `include_filter`. Run [`50686393557`](https://github.com/AndrexTheDev/Berlin-Underground-Voxel-Edition/actions/runs/50686393557) completed successfully: formatting/lint, offline geodata tests, GdUnit4 on Godot 4.6.3 and 4.7.2, the custom Godot + Voxel Tools build and tests, and embedded-PCK export/clean-install smoke passed on both official templates and the custom template. The explicit `include_filter` packages raw demo `.buvx` regions. Automated visual-QA captures were generated and uploaded at two aspect ratios but remain uninspected; desktop interactive/keyboard acceptance is outside the successful headless release-validation run. The 3-minute stage timeout, diagnostics, and 45-minute official-job cap remain. Long-range navigation beyond this bounded NPC patch, further interiors and scene streaming beyond this single generated region, destruction, multiplayer, licensed real-data validation, and target-device performance are not complete. Headless collision/physics checks do not demonstrate keyboard input. See [`docs/application-roadmap.md`](docs/application-roadmap.md) for status and gates.

## Run the playable demo

Open this folder in Godot 4.6+ and run the project (`F6`/`F5` or the main scene). Choose **Start offline demo** for the bundled procedural city, or **Open imported world…** and select a `region_index.json` produced by the geodata CLI. The demo needs no network connection or external dataset. `assets/demo_world/` contains only generated geometry and is reproducible with `python3 tools/geodata/create_demo_world.py`.

Controls: **WASD** move (and drive the nearby vehicle), **Space** jump, **Shift** sprint, **mouse** look, **F** enter/exit the demo vehicle, **G** use a nearby interior doorway/marker, **1–8** select a block, **left click** mine (tool hits accumulate), **right click** place (uses one inventory item), **Q** cycle tools, **I** show inventory, **E** open crafting beside a workbench, **−/=** slow/speed the world clock, **P** pause/resume the clock, and **Esc** toggle mouse capture. A left click recaptures the pointer after releasing it, including while driving. World edits, gameplay state, and per-world player/NPC/vehicle entity state are stored in separate files under Godot `user://saves/`; none modifies source BUVX files. Press Escape to release the pointer, then use **Main menu** to leave the world.

## GPU-free visual QA and rig tooling

The project now has a `SceneTree` capture runner at `tools/visual_qa.gd` and `scripts/run_visual_qa.sh`. It performs a headless import, then uses Xvfb plus Mesa software OpenGL to render nine checkpoints: player spawn, NPC feet at a region edge, vehicle wheels, a temporary runtime workbench, and exterior/interior views for the courtyard, backroom, and kiosk transitions. The runner checks ray-query ground contact, unit physics scales, camera framing, PNG dimensions/contrast/emptiness, and writes a JSON manifest. Optional debug overlays label the view; `--write-movie` requests a 90-frame, 30 FPS AVI. For example:

```sh
GODOT_BIN=/path/to/godot ./scripts/run_visual_qa.sh --resolution 1280x720 --debug-overlays
GODOT_BIN=/path/to/godot ./scripts/run_visual_qa.sh --resolution 1024x768
```

Captures go under ignored `artifacts/visual_qa/`; the CI matrix runs both aspect ratios and uploads its PNGs. This sandbox still lacks a local Godot/Xvfb/Mesa runtime (a 4.7.2 source-build attempt did not finish). CI run [49371051924](https://github.com/AndrexTheDev/Berlin-Underground-Voxel-Edition/actions/runs/49371051924) passed GdUnit4 on Godot 4.6.3 and 4.7.2, the 4.7.2 navigation smoke and rig audit, and automated captures at both resolutions; the capture artifact was uploaded. Manual PNG inspection is intentionally deferred at the user's request and is not claimed as passed.

The vehicle uses one pinned Kenney CC0 truck model, with source revision and SHA-256 in [`assets/attribution.json`](assets/attribution.json). Its root and wheel meshes are ground aligned; Jolt retains `CharacterBody3D` movement with per-wheel visual rotation rather than a full suspension/vehicle solver. `src/animation/humanoid_rig_audit.gd`, `tools/rig_audit.gd`, and the optional `tools/rig_rest_fixer.gd` provide read-only scale/pose checks, `BoneMap`/`SkeletonProfileHumanoid` mapping, and a non-destructive import hook that resets transient poses to their rest transforms. No humanoid model is currently bundled, so the fixer is not assigned to an asset import profile and there is no retargeted NPC animation to claim. Phantom Camera, sound, dialogue, and debug-draw addons remain deliberately absent; built-in cameras, schedules, and the QA overlay cover current needs.

## Engine and CI baseline

- `project.godot` explicitly selects `gl_compatibility` for desktop/mobile/web and Jolt Physics. Enhanced internal-edge removal is enabled for body contacts, ray queries, and motion queries over the voxel triangle meshes.
- FPS cap and physics tick rate are 60. The world scene uses one orthogonal directional light and procedural voxel meshes.
- Texture compression import is configured for ETC2/ASTC and S3TC/BPTC, while GPU-assisted import is disabled.
- 3D MSAA is disabled; both directional and positional shadow budgets are capped at 512.
- `.github/workflows/godot-ci.yml` runs GDScript formatting/lint, Python fixture tests, GdUnit4 v6.2.3 on Godot 4.6.3/4.7.2, matching official Linux release exports and clean-install smoke tests on both versions, a pinned Godot + Voxel Tools compile/import/test/export job, and software-rendered visual captures at 16:9 and 4:3.
- `export_presets.cfg` maintains Linux desktop x86_64 as the current release target with embedded project resources; `scripts/export_linux.sh` imports, exports, installs a matching template when supplied, then launches the normal main scene and demo smoke from a clean directory and isolated user-data home.
- `scripts/build_godot_voxel.sh` builds the custom module editor and Linux release template outside Git in `.godot-custom-build/`.
- `tools/geodata/import_regions.py` converts local source files into compressed, checksummed `.buvx` regions plus static GTFS sidecars and attribution manifests.

These settings establish a conservative iGPU baseline; they are **not** a benchmark or a guarantee of 60 FPS. No target-device performance claim is made until representative populated worlds are measured with Godot's Frame Profiler.

## Repository map

- `scenes/` — first-run menu, world session, first-person player, resident NPC, demo vehicle, and courtyard/backroom/kiosk transition markers.
- `src/core/`, `src/entities/`, `src/gameplay/`, `src/ui/`, `src/animation/` — session startup, stable entity registry, NPC schedule, vehicle controller, persistence, input, HUD, and read-only humanoid rig/profile audits.
- `src/world/voxel/` — BUVX decoder, index validation, streamed region meshes/collision, and versioned local edit saves.
- `scripts/` — custom engine build/module verification, playable-world smoke tests, GPU-free visual QA launcher, and rig-audit launcher.
- `tools/geodata/` — offline CLI importer, reproducible procedural demo-world generator, and standard-library fixtures.
- `tests/unit/` — GdUnit4 project/world/runtime tests plus M2 gameplay and M3 registry, NPC schedule/patrol, imported voxel navigation, courtyard/backroom/kiosk marker transitions, vehicle, and entity-save coverage.
- `assets/demo_world/` — tiny generated BUVX world used for the no-download first run; contains no real Berlin geodata.
- `assets/kenney/racing/` — one pinned Kenney low-poly vehicle model; provenance, license evidence, revision, and checksum are in `assets/attribution.json`.
- `assets/procedural/` — placeholder for future generated art; the BUVX demo itself remains procedural.
- `data/raw/` and `data/generated/` — ignored locations for user-supplied source datasets and processed imports. Large geodata is not committed.
- `docs/application-roadmap.md` — full application scope, milestones, and acceptance gates.
- `docs/phase-1-setup.md` — engine build and CI details; `docs/phase-2-geodata.md` — importer contract.
- `THIRD_PARTY_NOTICES.md` — component and tool sources, licenses, and pins.

## Build the custom Godot + Voxel Tools editor

Requires Linux, Git, Python 3.10+, SCons, a C++ compiler, and Godot's Linux build dependencies. The build script defaults to two compiler jobs to fit memory-limited machines.

```sh
python3 -m pip install --user scons
JOBS=2 ./scripts/build_godot_voxel.sh
```

The script fetches Godot `4.7.2-stable` and a pinned MIT-licensed `Zylann/godot_voxel` commit, builds the editor plus `template_release` with optional Voxel Tools GPU compute disabled, verifies `VoxelTerrain`, imports this project headlessly, and runs the BUVX demo/save plus imported-world navigation smoke tests. To try another compatible revision, set `GODOT_ENGINE_REF` and/or `GODOT_VOXEL_REF`. All fetched source/build output remains in the ignored `.godot-custom-build/` folder.

## Tests

CI runs `gdformat`/`gdlint`, the Python geodata/demo fixture suite, GdUnit4 on Godot 4.6.3 and 4.7.2, official Linux release exports and clean-install smoke tests on both versions, and a job that compiles the pinned custom Godot + Voxel Tools editor/release template, performs a clean headless import, then runs GdUnit4 and an exported release smoke against that custom build. GdUnit4 v6.2.3 receives `--ignoreHeadlessMode` in headless mode. Locally, run `python3 -m unittest discover -s tools/geodata/tests -v`; GDScript checks use `python3 -m pip install gdtoolkit==4.5.0` followed by `gdformat --check src tests scripts/*.gd` and `gdlint src tests scripts/*.gd`. Project-owned tools are checked separately with `gdformat --check tools/visual_qa.gd tools/rig_audit.gd tools/rig_rest_fixer.gd` and `gdlint` on the same files; addon directories are intentionally excluded. To export and test the maintained Linux x86_64 preset locally, install matching export templates and run `GODOT_BIN=/path/to/godot ./scripts/export_linux.sh`; to use the module-enabled release template, also set `GODOT_RELEASE_TEMPLATE=/path/to/godot.linuxbsd.template_release.x86_64`. The exported smoke is launched with `-- --buvx-export-smoke`, a normal runtime user argument that avoids `--script` path-override support disabled in standard release templates. The built-in headless physics/collision and export-smoke cases are not desktop keyboard/input tests.

## M1 playable world slice

The runtime reads `region_index.json`, validates relative `regions/*.buvx` paths and header metadata, recenters UTM region coordinates around the selected area, and loads only regions in the player streaming radius. Each loaded region generates exposed-face material surfaces and static collision. The first-person controller can break/place voxels; edits are written to a bounded, versioned JSON save under `user://saves/`, never into the source region. A malformed or mismatched save is preserved and disables editing for that session instead of being silently replaced. Missing map edges have collision boundaries, and falling below the world recovers to a safe spawn.

The checked-in world is a single synthetic region, not a Berlin reconstruction. With the locally compiled Godot 4.7.2 editor, the headless project import and playable-world smoke test pass. The earlier GitHub Actions run for the initial navigation commit `8b59563` separately verified the full Voxel Tools custom build/release template, clean import, both headless smoke scripts, and GdUnit on Godot 4.6.3 and 4.7.2. A one-off Linux/X11 release export with an external PCK also passed: the packaged demo index, attribution, and `.buvx` region matched the source bytes, and a temporary exported-world smoke scene loaded the demo world. The maintained single-file Linux x86_64 preset and clean-install exported-demo smoke are wired into CI. Official imports, exports, and normal-scene startup passed in runs `50683135342` and `50683757443`, but the old `--script` launch was ignored by the standard release templates, leaving the smoke to hit its wall-clock timeout without output. The release smoke now uses `-- --buvx-export-smoke`, routed by the normal main scene to a Node runner; the SceneTree wrapper remains for editor/custom-engine runs. Run `50685049843` confirmed the flag was recognized but exposed the scene-tree setup timing issue, now fixed with deferred insertion. Run `50685896880` then exposed the raw `.buvx` region missing from the embedded PCK; the export preset now explicitly includes demo-region `.buvx` files. Revalidate before claiming a full clean-install smoke pass. This does not replace desktop input/UX testing.

## M2 core gameplay implementation

The gameplay layer defines a 24-slot/100 kg inventory, stackable items and tools, five workbench recipes, material health and tool affinities, mining drops, and inventory-costed placement. Place the starter workbench and stand within range to open crafting. A separately versioned gameplay save stores inventory and logical time, with a v0 item-map migration path. The in-world clock drives day/night lighting and five time scales without changing Godot's physics rate. M2 unit/smoke coverage passes in the current headless suite; desktop input/UI playtesting is still required.

## M3 entity and vehicle vertical slice

The world has a stable entity registry and a bounded daily schedule for the demo resident. In the procedural world it follows a small, hand-authored street route; imported worlds build a voxel-column navigation patch with an 18-cell radius (at most 37×37 candidate cells) around the resident's dry spawn surface. It stitches compatible walkable cells across indexed adjacent regions, pins the regions that intersect the patch, and rebuilds the patch after a committed voxel edit. The patch rejects water, obstructed headroom, and unsafe height changes, and preserves a safe idle fallback when no connected route can be built. The courtyard/backroom transitions remain in the original building; a separate synthetic kiosk building elsewhere in the demo region has its own stable space ID and proximity-limited G-key route. Exterior, courtyard, backroom, and kiosk geometry all share the same generated BUVX region rather than separate streamed scenes/maps. Player space identity and transform round-trip through the per-world entity save. A nearby demo vehicle supports F-key enter/exit and WASD driving, with player control, collision, visibility, and camera handed off on boarding. Player, NPC, and vehicle state is stored per world in a versioned, size-bounded save. Headless tests cover bounded patch size, cross-region connectivity, water/obstacle/height rejection, NPC path movement, safe spawn/idle fallback, region pin/unpin, edit-driven route rebuilding, demo patrol, transitions and save/restore, door collision rays, and the player capsule traversing backroom and kiosk doorways in both directions with `CharacterBody3D.move_and_collide`, as well as vehicle handoff and persistence. The imported-world smoke uses two adjacent BUVX regions and checks that the resident pins and spans its neighbor, rebuilds after a saved edit, and physically crosses the region seam along its patrol. These physics regressions do not exercise keyboard input; **M3 is not complete**: desktop interaction, long-range navigation and broader AI beyond this bounded patch, further spaces/streaming, and destruction/rope systems remain open.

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
