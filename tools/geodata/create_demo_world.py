#!/usr/bin/env python3
"""Create the tiny, redistributable BUVX world used by the first-run game demo."""
from __future__ import annotations

import argparse
import json
import zlib
from pathlib import Path

from import_regions import MATERIAL_IDS, write_region


REGION_SIZE = 32
REGION_HEIGHT = 10
WORLD_ID = "demo-city-square-v1"


def build_demo_voxels() -> bytes:
    voxels = bytearray(REGION_SIZE * REGION_SIZE * REGION_HEIGHT)

    def set_voxel(x: int, y: int, z: int, material_id: int) -> None:
        if 0 <= x < REGION_SIZE and 0 <= y < REGION_HEIGHT and 0 <= z < REGION_SIZE:
            index = (y * REGION_SIZE + z) * REGION_SIZE + x
            voxels[index] = material_id

    # Two compact soil layers and an urban surface, with a four-cell asphalt street.
    for z in range(REGION_SIZE):
        for x in range(REGION_SIZE):
            set_voxel(x, 0, z, MATERIAL_IDS["earth"])
            set_voxel(x, 1, z, MATERIAL_IDS["earth"])
            surface_material = MATERIAL_IDS["asphalt"] if 14 <= z <= 17 else MATERIAL_IDS["concrete"]
            if 15 <= z <= 16 and x % 8 < 4:
                surface_material = MATERIAL_IDS["concrete"]
            set_voxel(x, 2, z, surface_material)

    # A walk-in brick courtyard building with a doorway, windows, and a flat roof.
    for z in range(4, 11):
        for x in range(4, 11):
            for y in range(3, 8):
                is_wall = x in (4, 10) or z in (4, 10)
                if is_wall:
                    is_door = z == 4 and x in (7, 8) and y in (3, 4)
                    is_window = (
                        y in (5, 6)
                        and (
                            (z in (4, 10) and x in (5, 9))
                            or (x in (4, 10) and z in (6, 8))
                        )
                    )
                    if not is_door:
                        set_voxel(x, y, z, MATERIAL_IDS["glass"] if is_window else MATERIAL_IDS["brick"])
            set_voxel(x, 8, z, MATERIAL_IDS["concrete"])

    # A brick divider bounds a 5 x 2 m rear room and leaves a door-sized opening.
    for x in range(5, 10):
        for y in range(3, 8):
            is_doorway = x == 6 and y in (3, 4)
            if not is_doorway:
                set_voxel(x, y, 7, MATERIAL_IDS["brick"])

    # A standalone brick kiosk has a walkable door, glazed windows, and a flat roof.
    for z in range(7, 13):
        for x in range(22, 28):
            for y in range(3, 6):
                is_wall = x in (22, 27) or z in (7, 12)
                if not is_wall:
                    continue
                is_doorway = z == 12 and x in (24, 25) and y in (3, 4)
                if is_doorway:
                    continue
                is_window = y in (4, 5) and (
                    (x in (22, 27) and z in (9, 10))
                    or (z == 7 and x in (24, 25))
                    or (z == 12 and x in (23, 26))
                )
                set_voxel(
                    x, y, z, MATERIAL_IDS["glass"] if is_window else MATERIAL_IDS["brick"]
                )
            set_voxel(x, 6, z, MATERIAL_IDS["wood"])

    # Shallow fountain basin: visible water, a low concrete rim, and a clear approach.
    for z in range(22, 27):
        for x in range(22, 27):
            if x in (22, 26) or z in (22, 26):
                set_voxel(x, 3, z, MATERIAL_IDS["concrete"])
            else:
                set_voxel(x, 3, z, MATERIAL_IDS["water"])

    return bytes(voxels)


def write_demo_world(output_dir: Path) -> dict[str, object]:
    output_dir.mkdir(parents=True, exist_ok=True)
    raw_voxels = build_demo_voxels()
    write_region(
        output_dir / "regions" / "r0_0.buvx",
        region_x=0,
        region_z=0,
        base_y=0,
        voxel_size_cm=100,
        width=REGION_SIZE,
        depth=REGION_SIZE,
        height=REGION_HEIGHT,
        voxels=raw_voxels,
    )
    region_record = {
        "file": "regions/r0_0.buvx",
        "region_x": 0,
        "region_z": 0,
        "origin_easting_m": 0,
        "origin_northing_m": 0,
        "base_elevation_m": 0,
        "width_voxels": REGION_SIZE,
        "depth_voxels": REGION_SIZE,
        "height_voxels": REGION_HEIGHT,
        "stored_voxels": sum(value != MATERIAL_IDS["air"] for value in raw_voxels),
        "payload_crc32": zlib.crc32(raw_voxels) & 0xFFFFFFFF,
    }
    index = {
        "format": "BUVX",
        "format_version": 1,
        "crs": "EPSG:25833",
        "axis_mapping": {"x": "easting", "z": "northing", "y": "height"},
        "voxel_size_m": 1.0,
        "region_size_voxels": REGION_SIZE,
        "bounds": {
            "min_easting": 0,
            "min_northing": 0,
            "max_easting": REGION_SIZE,
            "max_northing": REGION_SIZE,
        },
        "material_ids": MATERIAL_IDS,
        "region_files": [region_record],
        "transit_files": [],
        "attribution_file": "attribution.json",
        "world_id": WORLD_ID,
        "source_file_names": [],
        "feature_counts": {"buildings": 2, "roads": 1, "parks": 0, "water": 1},
        "dem_samples_in_bounds": REGION_SIZE * REGION_SIZE,
    }
    attribution = {
        "schema_version": 1,
        "project": "Berlin/Brandenburg Voxel Open World Sandbox",
        "crs": "EPSG:25833",
        "sources": [],
        "notice": "This small procedural first-run demo contains no external map, art, or transit data.",
    }
    (output_dir / "region_index.json").write_text(
        json.dumps(index, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    (output_dir / "attribution.json").write_text(
        json.dumps(attribution, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    return index


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output",
        type=Path,
        default=Path(__file__).resolve().parents[2] / "assets" / "demo_world",
        help="demo output directory (default: assets/demo_world)",
    )
    args = parser.parse_args()
    index = write_demo_world(args.output)
    print(
        "Created %d BUVX region(s) in %s (%d stored voxels)."
        % (
            len(index["region_files"]),
            args.output,
            index["region_files"][0]["stored_voxels"],
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
