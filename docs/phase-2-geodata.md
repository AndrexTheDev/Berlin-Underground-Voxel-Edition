# Phase 2 — Offline geodata import

## Pipeline contract

`tools/geodata/import_regions.py` reads only local files. It never fetches OSM, terrain, LoD2, GTFS, or real-time data. The importer clips to a user-supplied `XMIN,YMIN,XMAX,YMAX` in **EPSG:25833 (ETRS89 / UTM zone 33N)** and writes bounded outputs, so a whole-state extract is not voxelized into RAM at once. The output directory must be absent or empty; the importer never overwrites or mixes in stale region files. It builds in a sibling staging directory and atomically renames the completed set into place, leaving no partial output if validation/import fails.

Inputs:

- `--osm`: Geofabrik Brandenburg `.osm.pbf` (contains Berlin) or a normalized GeoJSON FeatureCollection. Raw PBF conversion uses GDAL/OGR layers `lines` and `multipolygons`, projected/clipped to EPSG:25833.
- `--dgm-berlin`, `--dgm-brandenburg`: repeatable ATKIS-DGM1 raster paths, ZIP archives containing raster tiles, or XYZ files. Raster inputs are cropped by `gdal_translate` and streamed as XYZ samples. For a custom source passed with `--dem-xyz`, also provide `--dem-xyz-license` and `--dem-xyz-attribution` so its notice is not guessed.
- `--lod2-berlin`, `--lod2-brandenburg`: repeatable CityGML/GML paths, ZIP archives containing GML/XML tiles, or normalized GeoJSON. Raw GML uses `ogr2ogr`; set `--lod2-layer` to the layer name in the supplied dataset if it is not `buildings`.
- `--gtfs`: local static VBB GTFS ZIP. The importer reads `stops`, `routes`, `trips`, and `stop_times`, plus optional service calendars, pathways, transfers, levels, shapes, agency, and feed information. There is no GTFS-RT access.

Python 3.10+ is required. GDAL is optional for already normalized fixture files. For raw PBF/GeoTIFF/GML it must include the relevant OSM, raster, and GML drivers. GDAL/OGR is an optional MIT-licensed upstream tool; it is not vendored. Python code and tests use only the standard library.

## Voxelization behavior

The default cell is 1 m, in horizontal 32 × 32 voxel regions. DGM samples establish terrain height and a three-voxel earth base. OSM highways are rasterized with class-based default widths (or a `width` tag), parks become earth surface, and canals/water features become water. OSM buildings use tags and a conservative fallback height; LoD2 features override them using height attributes or 3D roof elevations when present. Building materials map common brick, wood, glass, and concrete values to the local material palette. GTFS stops add a concrete station marker and are assigned to a region sidecar.

This is the Phase 2 conversion contract, not a complete reconstruction of every source feature: LoD2 roof/wall surfaces are currently **extruded from footprints/heights**, OSM multipolygons and lines are simplified to voxel surfaces, and doors, interiors, bridges, tunnels, and railway geometry are deferred to later phases. Large polygons/roads should be clipped to small AOIs and imported in regional batches.

## BUVX region format v1

All integer fields are little-endian. The fixed 36-byte header is followed by a zlib/DEFLATE-compressed byte-per-voxel payload.

| Offset | Type | Meaning |
| ---: | --- | --- |
| 0 | 4 bytes | ASCII magic `BUVX` |
| 4 | u16 | format version (`1`) |
| 6 | u16 | flags (`1` = zlib payload) |
| 8 | i32 | region X index |
| 12 | i32 | region Z index |
| 16 | i32 | absolute base Y voxel index |
| 20 | u16 | voxel size in centimeters |
| 22 | u16 | X width in voxels |
| 24 | u16 | Z depth in voxels |
| 26 | u16 | Y height in voxels |
| 28 | u32 | uncompressed payload length |
| 32 | u32 | CRC-32 of the uncompressed payload |

Payload order is Y-major, then Z, then X (X varies fastest). A voxel's byte is its material ID: `0 air`, `1 concrete`, `2 asphalt`, `3 brick`, `4 wood`, `5 glass`, `6 earth`, `7 water`. Chunk world origins are `region_x/z × region_size_voxels × voxel_size_m`; `base_y` is an absolute vertical voxel index. The Python writer validates dimensions, material IDs, and CRC. `VoxelRegionData` in GDScript verifies the same header, decompression, CRC, and voxel addressing. `VoxelWorldData` validates the regional index, constrains paths to `regions/*.buvx`, checks metadata against each loaded header, and lets `VoxelWorld` stream regions around the player. Each importer index includes per-region payload CRCs and a content-derived `world_id` so local edit saves are not accidentally reused for a different imported world.

Outputs:

- `regions/rX_Z.buvx` — compressed chunk data.
- `transit/rX_Z.json` — offline static schedule, stops/access links, service calendar, route metadata, and relevant shape points for stops in that chunk.
- `region_index.json` — projection, bounds, material palette, chunk list, per-region payload CRCs, content-derived world identity, and transit-sidecar list.
- `attribution.json` — dataset file names, license identifiers, and required credits for redistribution.

## Attribution and data handling

The output manifest retains the sources and notices supplied for this project:

- OSM/Geofabrik: `© OpenStreetMap contributors`, ODbL 1.0.
- Berlin ATKIS-DGM1 and LoD2: `dl-de-zero-2.0` (no attribution required by the Zero license; the source dataset name is still retained).
- Brandenburg DGM1 and LoD2: `dl-by-de/2.0` / `dl-de/by-2-0`, with `© GeoBasis-DE/LGB`.
- Static VBB GTFS: CC BY as provided by VBB, with `© VBB Verkehrsverbund Berlin-Brandenburg GmbH`.

Keep original provider metadata and any source-specific notice bundled with downloaded archives. `data/raw/` and `data/generated/` are Git-ignored except their README files; do not commit large extracts or derived city datasets. If the data supplier's metadata names a different license identifier or attribution string, update that source record before distributing generated regions.

## Headless tests

`python3 -m unittest discover -s tools/geodata/tests -v` creates tiny temporary GeoJSON/XYZ/GTFS fixtures; it does not download or commit external data and does not require GDAL. The CI workflow runs those tests on `ubuntu-latest`. GdUnit4 separately tests the Godot BUVX reader in headless mode on Godot 4.6.3 and 4.7.2.
