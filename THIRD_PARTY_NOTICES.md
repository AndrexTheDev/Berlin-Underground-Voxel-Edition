# Third-party components and tools (Phases 1–2)

No third-party engine/plugin source or binary is vendored in this repository. The build script and CI fetch the following projects from GitHub:

| Component | Use | License | Revision |
| --- | --- | --- | --- |
| [Godot Engine](https://github.com/godotengine/godot) | Runtime/editor | MIT | `4.7.2-stable` by default; override with `GODOT_ENGINE_REF` |
| [Voxel Tools / godot_voxel](https://github.com/Zylann/godot_voxel) | Custom Godot module | MIT | `44ef4bf1e9914fed7c02b5577c494ff11342d2d2` by default; override with `GODOT_VOXEL_REF` |
| [GdUnit4](https://github.com/godot-gdunit-labs/gdUnit4) | CI test framework only | MIT | `v6.2.3`, installed transiently by CI |
| [gdUnit4-action](https://github.com/godot-gdunit-labs/gdUnit4-action) | CI test runner | MIT | `v1.4.3` commit `379a0b1e41f07246c3d58b7e253bc4f1b90094c9` |
| [GDAL/OGR](https://github.com/OSGeo/gdal) | Optional local-file normalization for raw PBF, raster, and GML inputs | MIT | System-installed CLI; not vendored or used by fixture tests |

The custom engine sources and build products are kept under `.godot-custom-build/`, which is ignored by Git. The GdUnit4 plugin is installed only for the CI run and is also ignored. Review upstream license files whenever a dependency revision is intentionally changed.
