# Geodata CLI

See [`docs/phase-2-geodata.md`](../../docs/phase-2-geodata.md) for source requirements, attribution, CRS, current geometry simplifications, and the BUVX v1 binary contract.

Quick check without any third-party Python packages:

```sh
python3 -m unittest discover -s tools/geodata/tests -v
```

The bundled first-run demo can be regenerated with `python3 tools/geodata/create_demo_world.py`; it uses the same BUVX writer, includes a walk-in brick building with a partitioned backroom doorway, and contains no external data.

For raw `.osm.pbf`, GeoTIFF (including ZIPs containing raster tiles), or CityGML/GML (including ZIPs of GML/XML tiles), install GDAL/OGR with OSM PBF, raster, and GML drivers. Normalized GeoJSON must use EPSG:25833 coordinates; XYZ elevation inputs use `easting northing elevation` rows in that CRS. Custom `--dem-xyz` inputs require explicit license and attribution flags; use source-specific Berlin/Brandenburg DGM options when applicable. The importer only processes user-supplied local files and a bounded AOI; it does not download open data or use GTFS-RT.
