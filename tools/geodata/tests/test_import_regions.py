from __future__ import annotations

import json
import math
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import import_regions as geodata  # noqa: E402
import create_demo_world  # noqa: E402


class RegionFormatTests(unittest.TestCase):
    def test_binary_region_round_trip_and_checksum_validation(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "r1_2.buvx"
            geodata.write_region(
                path,
                region_x=1,
                region_z=2,
                base_y=-3,
                voxel_size_cm=100,
                width=2,
                depth=2,
                height=2,
                voxels=bytes((0, 1, 2, 3, 4, 5, 6, 7)),
            )
            decoded = geodata.read_region(path)
            self.assertEqual(decoded["region_x"], 1)
            self.assertEqual(decoded["region_z"], 2)
            self.assertEqual(decoded["base_y"], -3)
            self.assertEqual(decoded["voxels"], bytes(range(8)))

            original = path.read_bytes()
            corrupt = bytearray(original)
            corrupt[-1] ^= 0x01
            with self.assertRaisesRegex(geodata.PipelineError, "compressed|checksum"):
                geodata.read_region(bytes(corrupt))
            with self.assertRaisesRegex(geodata.PipelineError, "trailing data"):
                geodata.read_region(original + b"unexpected")

    def test_wgs84_to_utm33_is_in_the_berlin_area(self) -> None:
        easting, northing = geodata.wgs84_to_utm33(13.405, 52.52)
        self.assertAlmostEqual(easting, 391779.259, delta=0.02)
        self.assertAlmostEqual(northing, 5820072.160, delta=0.02)

    def test_xyz_reader_accepts_comma_csv_and_whitespace_rows(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "elevation.csv"
            path.write_text(
                "# fixture\neasting,northing,elevation\n391000.5,5820000.5,30\n"
                "391001.5 5820001.5 31\n",
                encoding="utf-8",
            )
            self.assertEqual(
                list(geodata._iter_xyz(path)),
                [(391000.5, 5820000.5, 30.0), (391001.5, 5820001.5, 31.0)],
            )

    def test_procedural_demo_world_uses_the_shared_buvx_writer(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary) / "demo"
            index = create_demo_world.write_demo_world(output)
            region_path = output / index["region_files"][0]["file"]
            region = geodata.read_region(region_path)
            self.assertEqual(index["world_id"], create_demo_world.WORLD_ID)
            self.assertEqual(index["feature_counts"]["buildings"], 2)
            self.assertEqual(region["width"], create_demo_world.REGION_SIZE)
            self.assertEqual(region["depth"], create_demo_world.REGION_SIZE)
            self.assertEqual(region["height"], create_demo_world.REGION_HEIGHT)
            self.assertEqual(region["region_x"], 0)
            self.assertEqual(region["region_z"], 0)
            self.assertEqual(region["voxels"], create_demo_world.build_demo_voxels())
            self.assertTrue((output / "attribution.json").is_file())

    def test_demo_has_walkable_backroom_and_standalone_kiosk(self) -> None:
        voxels = create_demo_world.build_demo_voxels()

        def voxel_at(x: int, y: int, z: int) -> int:
            index = (y * create_demo_world.REGION_SIZE + z) * create_demo_world.REGION_SIZE + x
            return voxels[index]

        brick = create_demo_world.MATERIAL_IDS["brick"]
        glass = create_demo_world.MATERIAL_IDS["glass"]
        wood = create_demo_world.MATERIAL_IDS["wood"]
        air = create_demo_world.MATERIAL_IDS["air"]
        # The courtyard building retains its clear divider doorway into the backroom.
        self.assertEqual(voxel_at(7, 3, 7), brick)
        self.assertEqual(voxel_at(6, 3, 7), air)
        self.assertEqual(voxel_at(6, 4, 7), air)
        self.assertEqual(voxel_at(6, 5, 7), brick)
        self.assertEqual(voxel_at(6, 3, 6), air)
        self.assertEqual(voxel_at(6, 3, 8), air)
        # The detached kiosk has solid walls, an open two-cell door, windows, and a roof.
        self.assertEqual(voxel_at(22, 3, 10), brick)
        self.assertEqual(voxel_at(22, 4, 10), glass)
        self.assertEqual(voxel_at(24, 3, 10), air)
        self.assertEqual(voxel_at(24, 3, 12), air)
        self.assertEqual(voxel_at(25, 4, 12), air)
        self.assertEqual(voxel_at(24, 5, 12), brick)
        self.assertEqual(voxel_at(23, 4, 12), glass)
        self.assertEqual(voxel_at(24, 3, 13), air)
        self.assertEqual(voxel_at(24, 6, 10), wood)

    def test_region_writer_rejects_invalid_header_values_and_materials(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "invalid.buvx"
            with self.assertRaisesRegex(geodata.PipelineError, "dimensions"):
                geodata.write_region(
                    path,
                    region_x=0,
                    region_z=0,
                    base_y=0,
                    voxel_size_cm=100,
                    width=0,
                    depth=1,
                    height=1,
                    voxels=b"",
                )
            with self.assertRaisesRegex(geodata.PipelineError, "material id"):
                geodata.write_region(
                    path,
                    region_x=0,
                    region_z=0,
                    base_y=0,
                    voxel_size_cm=100,
                    width=1,
                    depth=1,
                    height=1,
                    voxels=bytes((255,)),
                )


class OfflineImportTests(unittest.TestCase):
    def test_custom_xyz_requires_explicit_license_and_attribution(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source_paths = [
                root / name
                for name in ("osm.geojson", "gtfs.zip", "dem.xyz", "lod2.geojson")
            ]
            for source_path in source_paths:
                source_path.touch()
            args = geodata._parse_args(
                [
                    "--osm", str(source_paths[0]),
                    "--bounds", "391000,5820000,391032,5820032",
                    "--gtfs", str(source_paths[1]),
                    "--output", str(root / "generated"),
                    "--dem-xyz", str(source_paths[2]),
                    "--lod2-berlin", str(source_paths[3]),
                ]
            )
            with self.assertRaisesRegex(geodata.PipelineError, "license and --dem-xyz-attribution"):
                geodata.run_import(args)

    def test_import_refuses_nonempty_output_directory(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            output_path = root / "existing"
            output_path.mkdir()
            marker = output_path / "keep.txt"
            marker.write_text("existing output must not be overwritten", encoding="utf-8")
            args = geodata._parse_args(
                [
                    "--osm", str(root / "osm.geojson"),
                    "--bounds", "391000,5820000,391032,5820032",
                    "--gtfs", str(root / "gtfs.zip"),
                    "--output", str(output_path),
                    "--dgm-berlin", str(root / "dgm.xyz"),
                    "--lod2-berlin", str(root / "lod2.geojson"),
                ]
            )
            with self.assertRaisesRegex(geodata.PipelineError, "new or empty"):
                geodata.run_import(args)
            self.assertEqual(marker.read_text(encoding="utf-8"), "existing output must not be overwritten")

    def test_fixture_import_writes_regions_gtfs_and_attribution(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            easting, northing = geodata.wgs84_to_utm33(13.405, 52.52)
            bounds = (
                math.floor(easting) - 16,
                math.floor(northing) - 16,
                math.floor(easting) + 48,
                math.floor(northing) + 48,
            )
            bounds_text = ",".join(str(value) for value in bounds)
            osm_path = root / "osm.geojson"
            lod2_path = root / "berlin_lod2.geojson"
            dem_path = root / "dgm.xyz"
            gtfs_path = root / "vbb-static.zip"
            output_path = root / "generated"

            _write_geojson(
                osm_path,
                [
                    _feature(
                        {"highway": "residential", "width": "1"},
                        {"type": "LineString", "coordinates": [[easting + 2, northing + 4], [easting + 8, northing + 4]]},
                    ),
                    _feature(
                        {"waterway": "canal", "width": "3"},
                        {"type": "LineString", "coordinates": [[easting + 20, northing + 4], [easting + 26, northing + 4]]},
                    ),
                    _feature(
                        {"leisure": "park"},
                        _polygon(easting + 28, northing + 10, easting + 34, northing + 16),
                    ),
                    _feature(
                        {"building": "yes", "height": "4"},
                        _polygon(easting + 10, northing + 10, easting + 14, northing + 14),
                    ),
                ],
            )
            _write_geojson(
                lod2_path,
                [
                    _feature(
                        {"measuredHeight": "10", "building:material": "glass"},
                        _polygon(easting + 40, northing + 10, easting + 44, northing + 14),
                    )
                ],
            )
            with dem_path.open("w", encoding="utf-8") as dem:
                for y_cell in range(bounds[1], bounds[3]):
                    for x_cell in range(bounds[0], bounds[2]):
                        dem.write(f"{x_cell + 0.5} {y_cell + 0.5} 30.0\n")
            _write_gtfs(gtfs_path, 13.405, 52.52)

            result = geodata.main(
                [
                    "--osm",
                    str(osm_path),
                    "--bounds",
                    bounds_text,
                    "--gtfs",
                    str(gtfs_path),
                    "--output",
                    str(output_path),
                    "--dgm-berlin",
                    str(dem_path),
                    "--lod2-berlin",
                    str(lod2_path),
                ]
            )
            self.assertEqual(result, 0)

            index = json.loads((output_path / "region_index.json").read_text(encoding="utf-8"))
            self.assertEqual(index["crs"], "EPSG:25833")
            self.assertTrue(index["world_id"].startswith("buvx-"))
            self.assertGreater(len(index["region_files"]), 0)
            self.assertTrue(all("payload_crc32" in item for item in index["region_files"]))
            self.assertGreater(index["feature_counts"]["buildings"], 0)
            self.assertGreater(index["dem_samples_in_bounds"], 0)

            self.assertEqual(_voxel_at(output_path, easting + 4.5, northing + 4.5, 30), geodata.MATERIAL_IDS["asphalt"])
            self.assertEqual(_voxel_at(output_path, easting + 22.5, northing + 4.5, 30), geodata.MATERIAL_IDS["water"])
            self.assertEqual(_voxel_at(output_path, easting + 11.5, northing + 11.5, 31), geodata.MATERIAL_IDS["brick"])
            self.assertEqual(_voxel_at(output_path, easting + 41.5, northing + 11.5, 31), geodata.MATERIAL_IDS["glass"])
            self.assertEqual(_voxel_at(output_path, easting, northing, 30), geodata.MATERIAL_IDS["concrete"])

            attribution = json.loads((output_path / "attribution.json").read_text(encoding="utf-8"))
            credits = {source["attribution"] for source in attribution["sources"]}
            self.assertIn("© OpenStreetMap contributors", credits)
            self.assertIn("© VBB Verkehrsverbund Berlin-Brandenburg GmbH", credits)
            self.assertTrue(any(source["license"] == "dl-de-zero-2.0" for source in attribution["sources"]))

            transit_files = index["transit_files"]
            self.assertEqual(len(transit_files), 1)
            transit = json.loads((output_path / transit_files[0]["file"]).read_text(encoding="utf-8"))
            self.assertEqual(transit["schedule_source"], "static GTFS timetable; no GTFS-RT/live feed used")
            self.assertEqual([stop["stop_id"] for stop in transit["stops"]], ["stop-a"])
            self.assertEqual(transit["stops"][0]["stop_name"], "S+U Alexanderplatz")
            self.assertEqual(transit["stops"][0]["timetable"][0]["arrival_time"], "08:15:00")
            self.assertEqual(list(transit["routes"]), ["u1"])
            self.assertEqual(list(transit["shapes"]), ["shape-u1"])
            self.assertEqual(transit["routes"]["u1"]["route_short_name"], "U1")
            self.assertEqual(transit["calendar"][0]["service_id"], "weekday")
            self.assertGreaterEqual(len(transit["shapes"]["shape-u1"]), 2)

            failed_output = root / "height-limit-failure"
            failing_args = geodata._parse_args(
                [
                    "--osm", str(osm_path),
                    "--bounds", bounds_text,
                    "--gtfs", str(gtfs_path),
                    "--output", str(failed_output),
                    "--dgm-berlin", str(dem_path),
                    "--lod2-berlin", str(lod2_path),
                    "--max-region-height", "1",
                ]
            )
            with self.assertRaisesRegex(geodata.PipelineError, "vertical voxels"):
                geodata.run_import(failing_args)
            self.assertFalse(failed_output.exists())


def _feature(properties: dict[str, str], geometry: dict[str, object]) -> dict[str, object]:
    return {"type": "Feature", "properties": properties, "geometry": geometry}


def _polygon(min_x: float, min_z: float, max_x: float, max_z: float) -> dict[str, object]:
    return {
        "type": "Polygon",
        "coordinates": [[
            [min_x, min_z],
            [max_x, min_z],
            [max_x, max_z],
            [min_x, max_z],
            [min_x, min_z],
        ]],
    }


def _write_geojson(path: Path, features: list[dict[str, object]]) -> None:
    path.write_text(
        json.dumps({"type": "FeatureCollection", "features": features}),
        encoding="utf-8",
    )


def _write_gtfs(path: Path, longitude: float, latitude: float) -> None:
    tables = {
        "agency.txt": "agency_id,agency_name,agency_url,agency_timezone\na1,VBB,https://www.vbb.de/,Europe/Berlin\n",
        "routes.txt": (
            "route_id,agency_id,route_short_name,route_long_name,route_type\n"
            "u1,a1,U1,U-Bahn line 1,1\n"
            "b1,a1,RB1,Regional line,2\n"
        ),
        "trips.txt": (
            "route_id,service_id,trip_id,trip_headsign,direction_id,shape_id\n"
            "u1,weekday,trip-1,Uhlandstrasse,0,shape-u1\n"
            "b1,weekend,trip-2,Potsdam,0,shape-b1\n"
        ),
        "stops.txt": (
            "stop_id,stop_name,stop_lat,stop_lon,location_type,parent_station,level_id,wheelchair_boarding\n"
            f"stop-a,S+U Alexanderplatz,{latitude},{longitude},1,,level-0,1\n"
            "stop-b,Potsdam Hbf,52.4,13.1,0,,level-0,0\n"
        ),
        "stop_times.txt": (
            "trip_id,arrival_time,departure_time,stop_id,stop_sequence,pickup_type,drop_off_type\n"
            "trip-1,08:15:00,08:16:00,stop-a,1,0,0\n"
            "trip-2,09:15:00,09:16:00,stop-b,1,0,0\n"
        ),
        "calendar.txt": "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nweekday,1,1,1,1,1,0,0,20260101,20261231\n",
        "calendar_dates.txt": "service_id,date,exception_type\nweekday,20261225,2\n",
        "pathways.txt": "from_stop_id,to_stop_id,pathway_mode,is_bidirectional\nstop-a,stop-a,1,0\n",
        "transfers.txt": "from_stop_id,to_stop_id,transfer_type,min_transfer_time\nstop-a,stop-a,0,60\n",
        "levels.txt": "level_id,level_index,level_name\nlevel-0,0,street\n",
        "shapes.txt": (
            "shape_id,shape_pt_lat,shape_pt_lon,shape_pt_sequence,shape_dist_traveled\n"
            f"shape-u1,{latitude},{longitude},1,0\n"
            f"shape-u1,{latitude},{longitude + 0.001},2,100\n"
            "shape-b1,52.4,13.1,1,0\n"
            "shape-b1,52.401,13.11,2,100\n"
        ),
        "feed_info.txt": "feed_publisher_name,feed_publisher_url,feed_lang\nVBB,https://www.vbb.de/,de\n",
    }
    with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for name, content in tables.items():
            archive.writestr(name, content)


def _voxel_at(output_path: Path, easting: float, northing: float, absolute_y: int) -> int:
    region_size = 32
    cell_x = math.floor(easting)
    cell_z = math.floor(northing)
    region_x = math.floor(cell_x / region_size)
    region_z = math.floor(cell_z / region_size)
    region_path = output_path / "regions" / f"r{region_x}_{region_z}.buvx"
    region = geodata.read_region(region_path)
    local_x = cell_x - region_x * region_size
    local_z = cell_z - region_z * region_size
    local_y = absolute_y - region["base_y"]
    if local_y < 0 or local_y >= region["height"]:
        return geodata.MATERIAL_IDS["air"]
    index = (local_y * region["depth"] + local_z) * region["width"] + local_x
    return region["voxels"][index]


if __name__ == "__main__":
    unittest.main()
