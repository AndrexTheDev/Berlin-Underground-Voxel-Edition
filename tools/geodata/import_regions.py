#!/usr/bin/env python3
"""Offline Berlin/Brandenburg geodata normalizer and voxel-region writer.

Raw PBF, raster, and CityGML inputs are normalized with the optional GDAL/OGR
command-line tools. The actual clipping, voxelization, GTFS selection, binary
packing, and attribution manifest are implemented with the Python standard library.
All vector coordinates entering the voxelizer must be EPSG:25833 (UTM 33N).
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import math
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable, Iterator, TextIO


EPSG = "EPSG:25833"
MAGIC = b"BUVX"
FORMAT_VERSION = 1
FLAG_ZLIB = 1
REGION_HEADER = struct.Struct("<4sHHiiiHHHHII")
MATERIAL_IDS = {
    "air": 0,
    "concrete": 1,
    "asphalt": 2,
    "brick": 3,
    "wood": 4,
    "glass": 5,
    "earth": 6,
    "water": 7,
}
MAX_REGION_BYTES = 64 * 1024 * 1024
MAX_COMPRESSED_REGION_BYTES = MAX_REGION_BYTES + 1024 * 1024


class PipelineError(RuntimeError):
    """Raised for input, normalization, or output errors suitable for a CLI."""


@dataclass(frozen=True)
class Bounds:
    min_easting: float
    min_northing: float
    max_easting: float
    max_northing: float

    @classmethod
    def parse(cls, value: str) -> "Bounds":
        try:
            parts = [float(part.strip()) for part in value.split(",")]
        except ValueError as exc:
            raise argparse.ArgumentTypeError("bounds must be four numbers") from exc
        if len(parts) != 4:
            raise argparse.ArgumentTypeError("bounds must be xmin,ymin,xmax,ymax in EPSG:25833")
        bounds = cls(*parts)
        if not all(math.isfinite(part) for part in parts):
            raise argparse.ArgumentTypeError("bounds must be finite")
        if bounds.min_easting >= bounds.max_easting or bounds.min_northing >= bounds.max_northing:
            raise argparse.ArgumentTypeError("bounds minimums must be smaller than maximums")
        return bounds

    def contains(self, easting: float, northing: float) -> bool:
        return (
            self.min_easting <= easting < self.max_easting
            and self.min_northing <= northing < self.max_northing
        )

    def as_dict(self) -> dict[str, float]:
        return {
            "min_easting": self.min_easting,
            "min_northing": self.min_northing,
            "max_easting": self.max_easting,
            "max_northing": self.max_northing,
        }


@dataclass
class Chunk:
    region_x: int
    region_z: int
    ground_sums: dict[int, tuple[float, int]] = field(default_factory=dict)
    surfaces: dict[int, tuple[int, int, int]] = field(default_factory=dict)
    buildings: dict[int, list[tuple[int, int]]] = field(default_factory=dict)


class WorldBuilder:
    """Accumulates sparse terrain/surface/building cells and writes dense chunks."""

    def __init__(
        self,
        bounds: Bounds,
        voxel_size_m: float = 1.0,
        region_size: int = 32,
        soil_depth: int = 3,
        default_elevation_m: float = 0.0,
        max_building_height_m: float = 256.0,
        max_vertical_voxels: int = 512,
    ) -> None:
        voxel_cm = round(voxel_size_m * 100)
        if voxel_size_m <= 0 or abs(voxel_cm / 100.0 - voxel_size_m) > 1e-8:
            raise PipelineError("voxel size must be a positive whole number of centimeters")
        if not 1 <= voxel_cm <= 65535:
            raise PipelineError("voxel size is outside the BUVX header range")
        if not 1 <= region_size <= 65535:
            raise PipelineError("region size must be in the range 1..65535 voxels")
        if soil_depth < 1 or max_vertical_voxels < 1:
            raise PipelineError("soil depth and maximum region height must be positive")
        if max_building_height_m <= 0:
            raise PipelineError("maximum building height must be positive")

        self.bounds = bounds
        self.voxel_size_m = voxel_size_m
        self.voxel_size_cm = voxel_cm
        self.region_size = region_size
        self.soil_depth = soil_depth
        self.default_elevation_m = default_elevation_m
        self.max_building_height_m = max_building_height_m
        self.max_vertical_voxels = max_vertical_voxels
        self.region_width_m = region_size * voxel_size_m
        self.chunks: dict[tuple[int, int], Chunk] = {}
        self.dem_samples = 0
        self.features_used = {"buildings": 0, "roads": 0, "parks": 0, "water": 0}

    def _locate(self, easting: float, northing: float) -> tuple[Chunk, int, int, int] | None:
        if not self.bounds.contains(easting, northing):
            return None
        global_x = math.floor(easting / self.voxel_size_m)
        global_z = math.floor(northing / self.voxel_size_m)
        region_x = math.floor(global_x / self.region_size)
        region_z = math.floor(global_z / self.region_size)
        local_x = global_x - region_x * self.region_size
        local_z = global_z - region_z * self.region_size
        key = local_z * self.region_size + local_x
        chunk_key = (region_x, region_z)
        chunk = self.chunks.setdefault(chunk_key, Chunk(region_x, region_z))
        return chunk, local_x, local_z, key

    def add_dem_sample(self, easting: float, northing: float, elevation_m: float) -> bool:
        located = self._locate(easting, northing)
        if located is None or not math.isfinite(elevation_m):
            return False
        chunk, _, _, key = located
        total, count = chunk.ground_sums.get(key, (0.0, 0))
        chunk.ground_sums[key] = (total + elevation_m, count + 1)
        self.dem_samples += 1
        return True

    def _ground_y(self, chunk: Chunk, cell_key: int) -> int:
        sample = chunk.ground_sums.get(cell_key)
        elevation = sample[0] / sample[1] if sample else self.default_elevation_m
        return math.floor(elevation / self.voxel_size_m + 0.5)

    def add_surface_cell(
        self,
        easting: float,
        northing: float,
        material_id: int,
        priority: int,
        thickness: int = 1,
    ) -> bool:
        located = self._locate(easting, northing)
        if located is None:
            return False
        chunk, _, _, key = located
        current = chunk.surfaces.get(key)
        if current is None or priority >= current[0]:
            chunk.surfaces[key] = (priority, material_id, max(1, thickness))
        return True

    def add_building_cell(
        self,
        easting: float,
        northing: float,
        height_m: float,
        material_id: int,
        roof_elevation_m: float | None = None,
    ) -> bool:
        located = self._locate(easting, northing)
        if located is None:
            return False
        chunk, _, _, key = located
        ground_y = self._ground_y(chunk, key)
        clamped_height = min(max(height_m, self.voxel_size_m), self.max_building_height_m)
        top_y = ground_y + max(1, math.ceil(clamped_height / self.voxel_size_m))
        if roof_elevation_m is not None and math.isfinite(roof_elevation_m):
            roof_y = math.floor(roof_elevation_m / self.voxel_size_m + 0.5)
            top_y = max(top_y, min(roof_y, ground_y + math.ceil(self.max_building_height_m / self.voxel_size_m)))
        chunk.buildings.setdefault(key, []).append((top_y, material_id))
        return True

    def _cell_center(self, global_x: int, global_z: int) -> tuple[float, float]:
        return (
            (global_x + 0.5) * self.voxel_size_m,
            (global_z + 0.5) * self.voxel_size_m,
        )

    def add_polygon(
        self,
        rings: list[list[list[float]]],
        *,
        kind: str,
        material_id: int,
        height_m: float = 8.0,
        roof_elevation_m: float | None = None,
        thickness: int = 1,
    ) -> int:
        if not rings or not rings[0]:
            return 0
        exterior = rings[0]
        min_x = max(self.bounds.min_easting, min(float(point[0]) for point in exterior))
        max_x = min(self.bounds.max_easting, max(float(point[0]) for point in exterior))
        min_z = max(self.bounds.min_northing, min(float(point[1]) for point in exterior))
        max_z = min(self.bounds.max_northing, max(float(point[1]) for point in exterior))
        if min_x >= max_x or min_z >= max_z:
            return 0

        first_x = math.floor(min_x / self.voxel_size_m)
        last_x = math.floor((max_x - 1e-9) / self.voxel_size_m)
        first_z = math.floor(min_z / self.voxel_size_m)
        last_z = math.floor((max_z - 1e-9) / self.voxel_size_m)
        written = 0
        for global_z in range(first_z, last_z + 1):
            for global_x in range(first_x, last_x + 1):
                center_x, center_z = self._cell_center(global_x, global_z)
                if not self.bounds.contains(center_x, center_z):
                    continue
                if not _point_in_ring(center_x, center_z, rings[0]):
                    continue
                if any(_point_in_ring(center_x, center_z, hole) for hole in rings[1:]):
                    continue
                if kind == "building":
                    self.add_building_cell(
                        center_x, center_z, height_m, material_id, roof_elevation_m
                    )
                else:
                    self.add_surface_cell(center_x, center_z, material_id, _surface_priority(material_id), thickness)
                written += 1
        return written

    def add_line(
        self,
        points: list[list[float]],
        *,
        material_id: int,
        width_m: float,
        thickness: int = 1,
    ) -> int:
        if len(points) < 2:
            return 0
        radius = max(0, math.ceil(max(0.0, width_m) / (2.0 * self.voxel_size_m)) - 1)
        offsets = [
            (dx, dz)
            for dz in range(-radius, radius + 1)
            for dx in range(-radius, radius + 1)
            if dx * dx + dz * dz <= radius * radius
        ]
        if not offsets:
            offsets = [(0, 0)]
        written: set[tuple[int, int]] = set()
        for start, end in zip(points, points[1:]):
            clipped = _clip_segment(
                float(start[0]), float(start[1]), float(end[0]), float(end[1]), self.bounds
            )
            if clipped is None:
                continue
            x0 = math.floor(clipped[0] / self.voxel_size_m)
            z0 = math.floor(clipped[1] / self.voxel_size_m)
            x1 = math.floor(clipped[2] / self.voxel_size_m)
            z1 = math.floor(clipped[3] / self.voxel_size_m)
            for global_x, global_z in _bresenham(x0, z0, x1, z1):
                for dx, dz in offsets:
                    cell_x, cell_z = global_x + dx, global_z + dz
                    center_x, center_z = self._cell_center(cell_x, cell_z)
                    if not self.bounds.contains(center_x, center_z):
                        continue
                    self.add_surface_cell(
                        center_x,
                        center_z,
                        material_id,
                        _surface_priority(material_id),
                        thickness,
                    )
                    written.add((cell_x, cell_z))
        return len(written)

    def add_station(self, easting: float, northing: float) -> tuple[int, int] | None:
        located = self._locate(easting, northing)
        if located is None:
            return None
        chunk, local_x, local_z, key = located
        current = chunk.surfaces.get(key)
        if current is None or 40 >= current[0]:
            chunk.surfaces[key] = (40, MATERIAL_IDS["concrete"], 1)
        return chunk.region_x, chunk.region_z

    def write_regions(self, output_dir: Path) -> list[dict[str, Any]]:
        if self.dem_samples == 0:
            raise PipelineError("no valid DGM samples intersect the requested bounds")
        output_dir.mkdir(parents=True, exist_ok=True)
        region_records: list[dict[str, Any]] = []
        size = self.region_size
        horizontal_area = size * size

        for (region_x, region_z), chunk in sorted(self.chunks.items()):
            cell_keys = set(chunk.ground_sums) | set(chunk.surfaces) | set(chunk.buildings)
            if not cell_keys:
                continue
            ground_by_cell = {key: self._ground_y(chunk, key) for key in cell_keys}
            min_y = min(ground_by_cell.values()) - self.soil_depth + 1
            for key, (_, _, thickness) in chunk.surfaces.items():
                min_y = min(min_y, ground_by_cell[key] - thickness + 1)
            max_y = max(ground_by_cell.values())
            for key, buildings in chunk.buildings.items():
                if buildings:
                    max_y = max(max_y, max(top_y for top_y, _ in buildings))
            height = max_y - min_y + 1
            raw_size = horizontal_area * height
            if height <= 0 or height > self.max_vertical_voxels:
                raise PipelineError(
                    f"region {region_x},{region_z} needs {height} vertical voxels; "
                    f"configured maximum is {self.max_vertical_voxels}"
                )
            if raw_size > MAX_REGION_BYTES:
                raise PipelineError(f"region {region_x},{region_z} exceeds the BUVX safety limit")

            voxels = bytearray(raw_size)
            for cell_key, ground_y in ground_by_cell.items():
                for y in range(ground_y - self.soil_depth + 1, ground_y + 1):
                    _set_voxel(voxels, size, height, min_y, cell_key, y, MATERIAL_IDS["earth"])
            for cell_key, (_, material_id, thickness) in chunk.surfaces.items():
                ground_y = ground_by_cell[cell_key]
                for y in range(ground_y - thickness + 1, ground_y + 1):
                    _set_voxel(voxels, size, height, min_y, cell_key, y, material_id)
            for cell_key, buildings in chunk.buildings.items():
                ground_y = ground_by_cell[cell_key]
                for top_y, material_id in buildings:
                    for y in range(ground_y + 1, top_y + 1):
                        _set_voxel(voxels, size, height, min_y, cell_key, y, material_id)

            filename = f"r{region_x}_{region_z}.buvx"
            path = output_dir / filename
            write_region(
                path,
                region_x=region_x,
                region_z=region_z,
                base_y=min_y,
                voxel_size_cm=self.voxel_size_cm,
                width=size,
                depth=size,
                height=height,
                voxels=bytes(voxels),
            )
            region_records.append(
                {
                    "file": f"regions/{filename}",
                    "region_x": region_x,
                    "region_z": region_z,
                    "origin_easting_m": round(region_x * self.region_width_m, 3),
                    "origin_northing_m": round(region_z * self.region_width_m, 3),
                    "base_elevation_m": round(min_y * self.voxel_size_m, 3),
                    "width_voxels": size,
                    "depth_voxels": size,
                    "height_voxels": height,
                    "stored_voxels": sum(value != MATERIAL_IDS["air"] for value in voxels),
                    "payload_crc32": zlib.crc32(voxels) & 0xFFFFFFFF,
                }
            )
        return region_records


def _set_voxel(
    voxels: bytearray,
    width: int,
    height: int,
    base_y: int,
    cell_key: int,
    absolute_y: int,
    material_id: int,
) -> None:
    local_y = absolute_y - base_y
    if local_y < 0 or local_y >= height:
        return
    local_z, local_x = divmod(cell_key, width)
    index = (local_y * width * width) + (local_z * width) + local_x
    voxels[index] = material_id


def write_region(
    path: Path,
    *,
    region_x: int,
    region_z: int,
    base_y: int,
    voxel_size_cm: int,
    width: int,
    depth: int,
    height: int,
    voxels: bytes,
) -> None:
    dimensions = (width, depth, height)
    if any(value < 1 or value > 65535 for value in dimensions):
        raise PipelineError("region dimensions must each be in the range 1..65535 voxels")
    if not 1 <= voxel_size_cm <= 65535:
        raise PipelineError("voxel size must be in the range 1..65535 centimeters")
    signed_fields = (region_x, region_z, base_y)
    if any(value < -(2**31) or value >= 2**31 for value in signed_fields):
        raise PipelineError("region coordinates and base Y must fit signed 32-bit fields")
    expected_size = width * depth * height
    if expected_size > MAX_REGION_BYTES:
        raise PipelineError("region payload exceeds the BUVX safety limit")
    if len(voxels) != expected_size:
        raise PipelineError(f"region payload has {len(voxels)} bytes, expected {expected_size}")
    if any(value > max(MATERIAL_IDS.values()) for value in voxels):
        raise PipelineError("region payload contains an unknown material id")
    packed = zlib.compress(voxels, level=6)
    header = REGION_HEADER.pack(
        MAGIC,
        FORMAT_VERSION,
        FLAG_ZLIB,
        region_x,
        region_z,
        base_y,
        voxel_size_cm,
        width,
        depth,
        height,
        len(voxels),
        zlib.crc32(voxels) & 0xFFFFFFFF,
    )
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_bytes(header + packed)
    temporary.replace(path)


def read_region(data_or_path: bytes | Path) -> dict[str, Any]:
    if isinstance(data_or_path, Path):
        if data_or_path.stat().st_size > MAX_COMPRESSED_REGION_BYTES + REGION_HEADER.size:
            raise PipelineError("BUVX file exceeds the compressed-size safety limit")
        data = data_or_path.read_bytes()
    else:
        data = data_or_path
    if len(data) < REGION_HEADER.size:
        raise PipelineError("truncated BUVX header")
    if len(data) > MAX_COMPRESSED_REGION_BYTES + REGION_HEADER.size:
        raise PipelineError("BUVX file exceeds the compressed-size safety limit")
    (
        magic,
        version,
        flags,
        region_x,
        region_z,
        base_y,
        voxel_size_cm,
        width,
        depth,
        height,
        raw_size,
        checksum,
    ) = REGION_HEADER.unpack_from(data)
    if magic != MAGIC:
        raise PipelineError("invalid BUVX magic")
    if version != FORMAT_VERSION:
        raise PipelineError(f"unsupported BUVX version {version}")
    if flags != FLAG_ZLIB:
        raise PipelineError(f"unsupported BUVX flags {flags}")
    if not voxel_size_cm or not width or not depth or not height:
        raise PipelineError("invalid zero-sized BUVX dimensions")
    expected_size = width * depth * height
    if raw_size != expected_size or raw_size > MAX_REGION_BYTES:
        raise PipelineError("invalid or unsafe BUVX uncompressed size")
    decompressor = zlib.decompressobj()
    try:
        voxels = decompressor.decompress(data[REGION_HEADER.size :], raw_size + 1)
    except zlib.error as exc:
        raise PipelineError("invalid compressed BUVX payload") from exc
    if len(voxels) != raw_size:
        raise PipelineError("BUVX payload size does not match its header")
    if not decompressor.eof or decompressor.unconsumed_tail:
        raise PipelineError("truncated or oversized compressed BUVX payload")
    if decompressor.unused_data:
        raise PipelineError("unexpected trailing data after compressed BUVX payload")
    if (zlib.crc32(voxels) & 0xFFFFFFFF) != checksum:
        raise PipelineError("BUVX payload checksum mismatch")
    if any(value > max(MATERIAL_IDS.values()) for value in voxels):
        raise PipelineError("BUVX payload contains an unknown material id")
    return {
        "region_x": region_x,
        "region_z": region_z,
        "base_y": base_y,
        "voxel_size_cm": voxel_size_cm,
        "width": width,
        "depth": depth,
        "height": height,
        "voxels": voxels,
    }


def _surface_priority(material_id: int) -> int:
    return {
        MATERIAL_IDS["earth"]: 10,
        MATERIAL_IDS["asphalt"]: 20,
        MATERIAL_IDS["water"]: 30,
        MATERIAL_IDS["concrete"]: 40,
    }.get(material_id, 10)


def _point_in_ring(x: float, z: float, ring: list[list[float]]) -> bool:
    inside = False
    if len(ring) < 3:
        return False
    previous = ring[-1]
    for current in ring:
        x1, z1 = float(previous[0]), float(previous[1])
        x2, z2 = float(current[0]), float(current[1])
        if (z1 > z) != (z2 > z):
            crossing_x = (x2 - x1) * (z - z1) / (z2 - z1) + x1
            if x < crossing_x:
                inside = not inside
        previous = current
    return inside


def _clip_segment(
    x0: float, z0: float, x1: float, z1: float, bounds: Bounds
) -> tuple[float, float, float, float] | None:
    dx, dz = x1 - x0, z1 - z0
    t0, t1 = 0.0, 1.0
    limits = (
        (-dx, x0 - bounds.min_easting),
        (dx, bounds.max_easting - 1e-6 - x0),
        (-dz, z0 - bounds.min_northing),
        (dz, bounds.max_northing - 1e-6 - z0),
    )
    for p_value, q_value in limits:
        if p_value == 0:
            if q_value < 0:
                return None
            continue
        t = q_value / p_value
        if p_value < 0:
            if t > t1:
                return None
            t0 = max(t0, t)
        else:
            if t < t0:
                return None
            t1 = min(t1, t)
    return (
        x0 + t0 * dx,
        z0 + t0 * dz,
        x0 + t1 * dx,
        z0 + t1 * dz,
    )


def _bresenham(x0: int, z0: int, x1: int, z1: int) -> Iterator[tuple[int, int]]:
    dx = abs(x1 - x0)
    sx = 1 if x0 < x1 else -1
    dz = -abs(z1 - z0)
    sz = 1 if z0 < z1 else -1
    error = dx + dz
    while True:
        yield x0, z0
        if x0 == x1 and z0 == z1:
            break
        doubled_error = 2 * error
        if doubled_error >= dz:
            error += dz
            x0 += sx
        if doubled_error <= dx:
            error += dx
            z0 += sz


def _geometry_points(coordinates: Any) -> Iterator[list[float]]:
    if (
        isinstance(coordinates, (list, tuple))
        and len(coordinates) >= 2
        and isinstance(coordinates[0], (int, float))
        and isinstance(coordinates[1], (int, float))
    ):
        yield [float(value) for value in coordinates]
        return
    if isinstance(coordinates, (list, tuple)):
        for child in coordinates:
            yield from _geometry_points(child)


def _polygon_rings(geometry: dict[str, Any]) -> Iterator[list[list[list[float]]]]:
    kind = geometry.get("type")
    coordinates = geometry.get("coordinates", [])
    if kind == "Polygon":
        yield coordinates
    elif kind == "MultiPolygon":
        yield from coordinates
    elif kind == "GeometryCollection":
        for child in geometry.get("geometries", []):
            yield from _polygon_rings(child)


def _line_strings(geometry: dict[str, Any]) -> Iterator[list[list[float]]]:
    kind = geometry.get("type")
    coordinates = geometry.get("coordinates", [])
    if kind == "LineString":
        yield coordinates
    elif kind == "MultiLineString":
        yield from coordinates
    elif kind == "GeometryCollection":
        for child in geometry.get("geometries", []):
            yield from _line_strings(child)


def _parse_hstore(value: Any) -> dict[str, str]:
    if isinstance(value, dict):
        return {str(key): str(item) for key, item in value.items() if item is not None}
    if not isinstance(value, str):
        return {}
    pattern = re.compile(r'"((?:\\.|[^"\\])*)"\s*=>\s*"((?:\\.|[^"\\])*)"')
    return {
        key.replace('\\"', '"').replace('\\\\', '\\'): item.replace('\\"', '"').replace('\\\\', '\\')
        for key, item in pattern.findall(value)
    }


def _feature_tags(feature: dict[str, Any]) -> dict[str, str]:
    properties = feature.get("properties") or {}
    tags = {str(key): str(value) for key, value in properties.items() if value is not None}
    tags.update(_parse_hstore(properties.get("other_tags")))
    return tags


def _parse_length(value: Any) -> float | None:
    if value is None:
        return None
    match = re.search(r"[-+]?\d+(?:[.,]\d+)?", str(value))
    if not match:
        return None
    try:
        number = float(match.group(0).replace(",", "."))
    except ValueError:
        return None
    if str(value).strip().lower().endswith("km"):
        number *= 1000.0
    return number if math.isfinite(number) and number > 0 else None


def _building_height(tags: dict[str, str], default: float = 8.0) -> float:
    for key in ("height", "measuredHeight", "measured_height", "building:height"):
        value = _parse_length(tags.get(key))
        if value is not None:
            return value
    levels = _parse_length(tags.get("building:levels"))
    return levels * 3.0 if levels is not None else default


def _building_material(tags: dict[str, str]) -> int:
    value = (tags.get("building:material") or tags.get("material") or "brick").lower()
    if any(word in value for word in ("glass", "glazing")):
        return MATERIAL_IDS["glass"]
    if any(word in value for word in ("wood", "timber")):
        return MATERIAL_IDS["wood"]
    if any(word in value for word in ("concrete", "cement")):
        return MATERIAL_IDS["concrete"]
    return MATERIAL_IDS["brick"]


def _road_material(tags: dict[str, str]) -> tuple[int, float]:
    highway = tags.get("highway", "residential").lower()
    surface = (tags.get("surface") or "").lower()
    if any(token in surface for token in ("unpaved", "gravel", "dirt", "ground", "grass", "sand")):
        material = MATERIAL_IDS["earth"]
    elif surface == "concrete" or surface == "paving_stones":
        material = MATERIAL_IDS["concrete"]
    else:
        material = MATERIAL_IDS["asphalt"]
    default_width = {
        "motorway": 12.0,
        "trunk": 10.0,
        "primary": 8.0,
        "secondary": 7.0,
        "tertiary": 6.0,
        "residential": 5.0,
        "service": 4.0,
        "cycleway": 2.0,
        "footway": 1.5,
        "path": 1.5,
        "steps": 1.5,
    }.get(highway, 4.0)
    return material, _parse_length(tags.get("width")) or default_width


def apply_vector_feature(
    builder: WorldBuilder,
    feature: dict[str, Any],
    *,
    source: str,
    max_building_height_m: float,
) -> None:
    geometry = feature.get("geometry")
    if not isinstance(geometry, dict):
        return
    tags = _feature_tags(feature)
    polygons = list(_polygon_rings(geometry))
    lines = list(_line_strings(geometry))
    points = list(_geometry_points(geometry.get("coordinates", [])))

    if source == "lod2":
        is_building = bool(polygons)
    else:
        is_building = tags.get("building", "").lower() not in ("", "no", "false")
    if is_building:
        height_m = min(_building_height(tags), max_building_height_m)
        material_id = _building_material(tags)
        z_values = [point[2] for point in points if len(point) > 2 and math.isfinite(point[2])]
        roof_elevation = max(z_values) if z_values else None
        for rings in polygons:
            if builder.add_polygon(
                rings,
                kind="building",
                material_id=material_id,
                height_m=height_m,
                roof_elevation_m=roof_elevation,
            ):
                builder.features_used["buildings"] += 1
        return

    waterway = tags.get("waterway", "").lower()
    water_polygon = (
        tags.get("natural", "").lower() == "water"
        or bool(tags.get("water", ""))
        or tags.get("landuse", "").lower() == "reservoir"
    )
    if waterway or water_polygon:
        width = _parse_length(tags.get("width")) or (12.0 if waterway in ("river", "canal") else 4.0)
        if polygons:
            for rings in polygons:
                if builder.add_polygon(
                    rings,
                    kind="surface",
                    material_id=MATERIAL_IDS["water"],
                    thickness=2,
                ):
                    builder.features_used["water"] += 1
        else:
            for line in lines:
                if builder.add_line(line, material_id=MATERIAL_IDS["water"], width_m=width, thickness=2):
                    builder.features_used["water"] += 1
        return

    if tags.get("leisure", "").lower() == "park" or tags.get("landuse", "").lower() == "park":
        for rings in polygons:
            if builder.add_polygon(
                rings, kind="surface", material_id=MATERIAL_IDS["earth"]
            ):
                builder.features_used["parks"] += 1
        return

    if tags.get("highway"):
        material_id, width = _road_material(tags)
        if polygons:
            for rings in polygons:
                if builder.add_polygon(rings, kind="surface", material_id=material_id):
                    builder.features_used["roads"] += 1
        else:
            for line in lines:
                if builder.add_line(line, material_id=material_id, width_m=width):
                    builder.features_used["roads"] += 1


def _iter_geojson_features(path: Path) -> Iterator[dict[str, Any]]:
    """Read a GeoJSON FeatureCollection without retaining all features in memory."""
    decoder = json.JSONDecoder()
    with path.open("r", encoding="utf-8-sig") as source:
        buffer = ""
        position = 0
        array_started = False
        while not array_started:
            match = re.search(r'"features"\s*:\s*\[', buffer)
            if match:
                position = match.end()
                array_started = True
                break
            chunk = source.read(64 * 1024)
            if not chunk:
                raise PipelineError(f"{path} is not a GeoJSON FeatureCollection")
            buffer += chunk
        while True:
            while position < len(buffer) and buffer[position].isspace():
                position += 1
            if position < len(buffer) and buffer[position] == ",":
                position += 1
                continue
            if position < len(buffer) and buffer[position] == "]":
                return
            if position >= len(buffer):
                chunk = source.read(64 * 1024)
                if not chunk:
                    raise PipelineError(f"truncated GeoJSON FeatureCollection: {path}")
                buffer = buffer[position:] + chunk
                position = 0
                continue
            try:
                feature, next_position = decoder.raw_decode(buffer, position)
            except json.JSONDecodeError as exc:
                chunk = source.read(64 * 1024)
                if not chunk:
                    raise PipelineError(f"invalid or truncated GeoJSON in {path}: {exc}") from exc
                buffer = buffer[position:] + chunk
                position = 0
                continue
            position = next_position
            if isinstance(feature, dict) and feature.get("type") == "Feature":
                yield feature
            if position > 128 * 1024:
                buffer = buffer[position:]
                position = 0


def _iter_xyz(path: Path) -> Iterator[tuple[float, float, float]]:
    header_pending = True
    with path.open("r", encoding="utf-8-sig") as source:
        for line_number, line in enumerate(source, 1):
            stripped = line.strip()
            if not stripped or stripped.startswith("#"):
                continue
            parts = next(csv.reader([line], skipinitialspace=True)) if "," in line else stripped.split()
            parts = [part.strip() for part in parts]
            if len(parts) < 3:
                continue
            if header_pending and {part.lower() for part in parts[:3]} & {"x", "easting", "east"}:
                header_pending = False
                continue
            header_pending = False
            try:
                x, y, elevation = (float(value) for value in parts[:3])
            except ValueError as exc:
                raise PipelineError(f"invalid XYZ row at {path}:{line_number}") from exc
            if math.isfinite(x) and math.isfinite(y) and math.isfinite(elevation) and elevation > -9998:
                yield x, y, elevation


def _require_tool(name: str) -> str:
    binary = shutil.which(name)
    if not binary:
        raise PipelineError(
            f"{name} is required to normalize this raw source. Install the MIT-licensed GDAL/OGR CLI tools, "
            "or provide the normalized EPSG:25833 GeoJSON/XYZ input instead."
        )
    return binary


def _run_ogr2ogr(
    source: str | Path,
    destination: Path,
    bounds: Bounds,
    *,
    layer: str | None = None,
) -> None:
    command = [
        _require_tool("ogr2ogr"),
        "-overwrite",
        "-f",
        "GeoJSON",
        "-t_srs",
        EPSG,
        "-spat_srs",
        EPSG,
        "-spat",
        str(bounds.min_easting),
        str(bounds.min_northing),
        str(bounds.max_easting),
        str(bounds.max_northing),
        "-lco",
        "RFC7946=NO",
        str(destination),
        str(source),
    ]
    if layer:
        command.append(layer)
    try:
        subprocess.run(command, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    except subprocess.CalledProcessError as exc:
        detail = (exc.stderr or "").strip()
        raise PipelineError(f"ogr2ogr failed for {source}: {detail or exc.returncode}") from exc


def _prepare_osm(path: Path, temporary_dir: Path, bounds: Bounds) -> list[Path]:
    if path.suffix.lower() in {".json", ".geojson"}:
        return [path]
    if path.suffix.lower() != ".pbf":
        raise PipelineError("--osm must be an .osm.pbf file or a normalized EPSG:25833 GeoJSON FeatureCollection")
    output_paths: list[Path] = []
    for layer in ("lines", "multipolygons"):
        destination = temporary_dir / f"osm-{layer}.geojson"
        _run_ogr2ogr(path, destination, bounds, layer=layer)
        output_paths.append(destination)
    return output_paths


def _zip_members(path: Path, suffixes: set[str], label: str) -> list[str]:
    try:
        with zipfile.ZipFile(path) as archive:
            members = sorted(
                name
                for name in archive.namelist()
                if not name.endswith("/") and Path(name).suffix.lower() in suffixes
            )
    except (OSError, zipfile.BadZipFile) as exc:
        raise PipelineError(f"invalid {label} ZIP archive: {path}") from exc
    if not members:
        raise PipelineError(f"{label} ZIP contains no supported files: {path}")
    return members


def _vsizip_path(archive_path: Path, member: str) -> str:
    # GDAL's /vsizip/ handler accepts an absolute archive path followed by the member path.
    return f"/vsizip/{archive_path.resolve()}/{member}"


def _prepare_dgm(path: Path, temporary_dir: Path, bounds: Bounds) -> list[Path]:
    if path.suffix.lower() in {".xyz", ".txt", ".csv"}:
        return [path]
    raster_sources: list[str | Path]
    if path.suffix.lower() == ".zip":
        raster_sources = [_vsizip_path(path, member) for member in _zip_members(
            path, {".tif", ".tiff", ".vrt", ".asc", ".img"}, "DGM1 raster"
        )]
    else:
        raster_sources = [path]

    outputs: list[Path] = []
    for source in raster_sources:
        destination = temporary_dir / f"dem-{len(list(temporary_dir.glob('dem-*.xyz')))}.xyz"
        command = [
            _require_tool("gdal_translate"),
            "-q",
            "-of",
            "XYZ",
            "-projwin",
            str(bounds.min_easting),
            str(bounds.max_northing),
            str(bounds.max_easting),
            str(bounds.min_northing),
            "-projwin_srs",
            EPSG,
            str(source),
            str(destination),
        ]
        try:
            subprocess.run(command, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        except subprocess.CalledProcessError as exc:
            detail = (exc.stderr or "").strip()
            raise PipelineError(f"gdal_translate failed for {source}: {detail or exc.returncode}") from exc
        outputs.append(destination)
    return outputs


def _prepare_lod2(path: Path, temporary_dir: Path, bounds: Bounds, layer: str) -> list[Path]:
    if path.suffix.lower() in {".json", ".geojson"}:
        return [path]
    if path.suffix.lower() == ".zip":
        sources: list[str | Path] = [
            _vsizip_path(path, member)
            for member in _zip_members(path, {".gml", ".xml"}, "LoD2 GML")
        ]
    elif path.suffix.lower() in {".gml", ".xml"}:
        sources = [path]
    else:
        raise PipelineError("LoD2 input must be GML/XML, a ZIP of GML/XML, or normalized EPSG:25833 GeoJSON")

    outputs: list[Path] = []
    for source in sources:
        destination = temporary_dir / f"lod2-{len(list(temporary_dir.glob('lod2-*.geojson')))}.geojson"
        _run_ogr2ogr(source, destination, bounds, layer=layer)
        outputs.append(destination)
    return outputs


def _read_csv_member(archive: zipfile.ZipFile, table_name: str) -> Iterator[dict[str, str]]:
    names = [name for name in archive.namelist() if Path(name).name.lower() == table_name.lower()]
    if not names:
        raise PipelineError(f"GTFS archive is missing required table {table_name}")
    with archive.open(names[0], "r") as member:
        import io

        text_stream: TextIO = io.TextIOWrapper(member, encoding="utf-8-sig", newline="")
        reader = csv.DictReader(text_stream)
        for row in reader:
            yield {str(key): (value or "").strip() for key, value in row.items() if key is not None}


def _read_optional_csv(archive: zipfile.ZipFile, table_name: str) -> list[dict[str, str]]:
    if not any(Path(name).name.lower() == table_name.lower() for name in archive.namelist()):
        return []
    return list(_read_csv_member(archive, table_name))


def wgs84_to_utm33(longitude: float, latitude: float) -> tuple[float, float]:
    """Convert WGS84 lon/lat to ETRS89 / UTM zone 33N (EPSG:25833)."""
    if not (-180.0 <= longitude <= 180.0 and -90.0 <= latitude <= 90.0):
        raise ValueError("longitude/latitude out of range")
    semi_major = 6378137.0
    flattening = 1.0 / 298.257222101  # GRS80, ETRS89
    eccentricity_sq = flattening * (2.0 - flattening)
    eccentricity_prime_sq = eccentricity_sq / (1.0 - eccentricity_sq)
    scale = 0.9996
    lat = math.radians(latitude)
    lon = math.radians(longitude)
    central_meridian = math.radians(15.0)
    sin_lat = math.sin(lat)
    cos_lat = math.cos(lat)
    tan_lat = math.tan(lat)
    n = semi_major / math.sqrt(1.0 - eccentricity_sq * sin_lat * sin_lat)
    t = tan_lat * tan_lat
    c = eccentricity_prime_sq * cos_lat * cos_lat
    a = cos_lat * (lon - central_meridian)
    e2 = eccentricity_sq * eccentricity_sq
    e3 = e2 * eccentricity_sq
    m = semi_major * (
        (1.0 - eccentricity_sq / 4.0 - 3.0 * e2 / 64.0 - 5.0 * e3 / 256.0) * lat
        - (3.0 * eccentricity_sq / 8.0 + 3.0 * e2 / 32.0 + 45.0 * e3 / 1024.0) * math.sin(2.0 * lat)
        + (15.0 * e2 / 256.0 + 45.0 * e3 / 1024.0) * math.sin(4.0 * lat)
        - (35.0 * e3 / 3072.0) * math.sin(6.0 * lat)
    )
    easting = 500000.0 + scale * n * (
        a
        + (1.0 - t + c) * a**3 / 6.0
        + (5.0 - 18.0 * t + t * t + 72.0 * c - 58.0 * eccentricity_prime_sq) * a**5 / 120.0
    )
    northing = scale * (
        m
        + n
        * tan_lat
        * (
            a * a / 2.0
            + (5.0 - t + 9.0 * c + 4.0 * c * c) * a**4 / 24.0
            + (61.0 - 58.0 * t + t * t + 600.0 * c - 330.0 * eccentricity_prime_sq) * a**6 / 720.0
        )
    )
    return easting, northing


def _read_gtfs(
    path: Path,
    builder: WorldBuilder,
    output_dir: Path,
) -> list[dict[str, Any]]:
    try:
        archive = zipfile.ZipFile(path)
    except (OSError, zipfile.BadZipFile) as exc:
        raise PipelineError(f"invalid GTFS ZIP archive: {path}") from exc
    with archive:
        stops: dict[str, dict[str, Any]] = {}
        stops_by_region: dict[tuple[int, int], list[dict[str, Any]]] = {}
        for row in _read_csv_member(archive, "stops.txt"):
            stop_id = row.get("stop_id", "")
            try:
                latitude = float(row.get("stop_lat", ""))
                longitude = float(row.get("stop_lon", ""))
                easting, northing = wgs84_to_utm33(longitude, latitude)
            except (ValueError, TypeError):
                continue
            if not stop_id or not builder.bounds.contains(easting, northing):
                continue
            region_key = builder.add_station(easting, northing)
            if region_key is None:
                continue
            stop = {
                "stop_id": stop_id,
                "stop_name": row.get("stop_name", ""),
                "stop_code": row.get("stop_code", ""),
                "stop_lat": latitude,
                "stop_lon": longitude,
                "easting_m": round(easting, 3),
                "northing_m": round(northing, 3),
                "location_type": row.get("location_type", "0"),
                "parent_station": row.get("parent_station", ""),
                "level_id": row.get("level_id", ""),
                "wheelchair_boarding": row.get("wheelchair_boarding", ""),
                "routes": [],
                "timetable": [],
            }
            stops[stop_id] = stop
            stops_by_region.setdefault(region_key, []).append(stop)

        if not stops:
            raise PipelineError("the supplied static GTFS feed has no stops inside the requested bounds")

        all_routes = {
            row.get("route_id", ""): row
            for row in _read_csv_member(archive, "routes.txt")
            if row.get("route_id")
        }
        trips: dict[str, dict[str, str]] = {}
        for row in _read_csv_member(archive, "trips.txt"):
            trip_id = row.get("trip_id", "")
            if trip_id:
                trips[trip_id] = row

        used_route_ids: set[str] = set()
        used_service_ids: set[str] = set()
        used_shape_ids: set[str] = set()
        for row in _read_csv_member(archive, "stop_times.txt"):
            stop = stops.get(row.get("stop_id", ""))
            if stop is None:
                continue
            trip = trips.get(row.get("trip_id", ""), {})
            route_id = trip.get("route_id", "")
            service_id = trip.get("service_id", "")
            if route_id:
                used_route_ids.add(route_id)
                if route_id not in stop["routes"]:
                    stop["routes"].append(route_id)
            if service_id:
                used_service_ids.add(service_id)
            if trip.get("shape_id"):
                used_shape_ids.add(trip["shape_id"])
            stop["timetable"].append(
                {
                    "trip_id": row.get("trip_id", ""),
                    "route_id": route_id,
                    "service_id": service_id,
                    "arrival_time": row.get("arrival_time", ""),
                    "departure_time": row.get("departure_time", ""),
                    "stop_sequence": row.get("stop_sequence", ""),
                    "stop_headsign": row.get("stop_headsign", ""),
                    "pickup_type": row.get("pickup_type", ""),
                    "drop_off_type": row.get("drop_off_type", ""),
                }
            )
        for stop in stops.values():
            stop["timetable"].sort(key=lambda item: (item["arrival_time"], item["trip_id"]))
            stop["routes"].sort()

        routes = {route_id: all_routes[route_id] for route_id in sorted(used_route_ids) if route_id in all_routes}
        calendar = [
            row for row in _read_optional_csv(archive, "calendar.txt")
            if row.get("service_id") in used_service_ids
        ]
        calendar_dates = [
            row for row in _read_optional_csv(archive, "calendar_dates.txt")
            if row.get("service_id") in used_service_ids
        ]
        local_stop_ids = set(stops)
        local_level_ids = {stop["level_id"] for stop in stops.values() if stop["level_id"]}
        pathways = [
            row for row in _read_optional_csv(archive, "pathways.txt")
            if row.get("from_stop_id") in local_stop_ids or row.get("to_stop_id") in local_stop_ids
        ]
        transfers = [
            row for row in _read_optional_csv(archive, "transfers.txt")
            if row.get("from_stop_id") in local_stop_ids or row.get("to_stop_id") in local_stop_ids
        ]
        levels = [
            row for row in _read_optional_csv(archive, "levels.txt")
            if row.get("level_id") in local_level_ids
        ]
        agencies = _read_optional_csv(archive, "agency.txt")
        feed_info = _read_optional_csv(archive, "feed_info.txt")

        shapes: dict[str, list[dict[str, Any]]] = {}
        if used_shape_ids and any(Path(name).name.lower() == "shapes.txt" for name in archive.namelist()):
            for row in _read_csv_member(archive, "shapes.txt"):
                shape_id = row.get("shape_id", "")
                if shape_id not in used_shape_ids:
                    continue
                try:
                    easting, northing = wgs84_to_utm33(
                        float(row.get("shape_pt_lon", "")), float(row.get("shape_pt_lat", ""))
                    )
                except (ValueError, TypeError):
                    continue
                shapes.setdefault(shape_id, []).append(
                    {
                        "sequence": row.get("shape_pt_sequence", ""),
                        "easting_m": round(easting, 3),
                        "northing_m": round(northing, 3),
                        "distance_traveled": row.get("shape_dist_traveled", ""),
                    }
                )
        for points in shapes.values():
            points.sort(key=lambda item: int(item["sequence"] or 0))

        transit_dir = output_dir / "transit"
        transit_dir.mkdir(parents=True, exist_ok=True)
        transit_files: list[dict[str, Any]] = []
        for (region_x, region_z), region_stops in sorted(stops_by_region.items()):
            region_stop_ids = {stop["stop_id"] for stop in region_stops}
            region_routes = {
                route_id
                for stop in region_stops
                for route_id in stop["routes"]
            }
            region_services = {
                schedule["service_id"]
                for stop in region_stops
                for schedule in stop["timetable"]
                if schedule["service_id"]
            }
            region_shape_ids = {
                trip.get("shape_id", "")
                for trip in trips.values()
                if trip.get("route_id", "") in region_routes and trip.get("shape_id")
            }
            payload = {
                "schema_version": 1,
                "crs": EPSG,
                "schedule_source": "static GTFS timetable; no GTFS-RT/live feed used",
                "region_x": region_x,
                "region_z": region_z,
                "attribution": "© VBB Verkehrsverbund Berlin-Brandenburg GmbH",
                "agency": agencies,
                "routes": {key: value for key, value in routes.items() if key in region_routes},
                "stops": region_stops,
                "calendar": [row for row in calendar if row.get("service_id") in region_services],
                "calendar_dates": [
                    row for row in calendar_dates if row.get("service_id") in region_services
                ],
                "pathways": [
                    row for row in pathways
                    if row.get("from_stop_id") in region_stop_ids or row.get("to_stop_id") in region_stop_ids
                ],
                "transfers": [
                    row for row in transfers
                    if row.get("from_stop_id") in region_stop_ids or row.get("to_stop_id") in region_stop_ids
                ],
                "levels": [row for row in levels if row.get("level_id") in local_level_ids],
                "shapes": {key: value for key, value in shapes.items() if key in region_shape_ids},
                "feed_info": feed_info,
            }
            filename = f"r{region_x}_{region_z}.json"
            _write_json(transit_dir / filename, payload)
            transit_files.append(
                {"file": f"transit/{filename}", "region_x": region_x, "region_z": region_z}
            )
        return transit_files


def _write_json(path: Path, payload: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    temporary.replace(path)


def _source_record(dataset: str, path: Path, license_id: str, attribution: str, **extra: Any) -> dict[str, Any]:
    return {
        "dataset": dataset,
        "file": path.name,
        "license": license_id,
        "attribution": attribution,
        **extra,
    }


def _attributions(args: argparse.Namespace) -> list[dict[str, Any]]:
    sources = [
        _source_record(
            "Geofabrik Brandenburg extract (includes Berlin)",
            args.osm,
            "Open Database License (ODbL) 1.0",
            "© OpenStreetMap contributors",
            license_url="https://opendatacommons.org/licenses/odbl/1-0/",
        ),
        _source_record(
            "VBB static GTFS target timetable",
            args.gtfs,
            "CC BY (as supplied by VBB)",
            "© VBB Verkehrsverbund Berlin-Brandenburg GmbH",
        ),
    ]
    for path in args.dgm_berlin:
        sources.append(
            _source_record(
                "ATKIS-DGM1 Berlin",
                path,
                "dl-de-zero-2.0",
                "ATKIS-DGM1 Berlin; dl-de-zero-2.0 (no attribution required by the Zero license)",
            )
        )
    for path in args.dgm_brandenburg:
        sources.append(
            _source_record(
                "DGM1 Brandenburg",
                path,
                "dl-by-de/2.0 (also identified as dl-de/by-2-0)",
                "© GeoBasis-DE/LGB",
            )
        )
    for path in args.lod2_berlin:
        sources.append(
            _source_record(
                "LoD2 building models Berlin",
                path,
                "dl-de-zero-2.0",
                "LoD2-Gebäudemodelle Berlin; dl-de-zero-2.0 (no attribution required by the Zero license)",
            )
        )
    for path in args.lod2_brandenburg:
        sources.append(
            _source_record(
                "LoD2 building models Brandenburg",
                path,
                "dl-by-de/2.0 (also identified as dl-de/by-2-0)",
                "© GeoBasis-DE/LGB",
            )
        )
    for path in args.dem_xyz:
        sources.append(
            _source_record(
                "User-supplied normalized XYZ elevation input",
                path,
                args.dem_xyz_license,
                args.dem_xyz_attribution,
            )
        )
    return sources


def _parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Convert local Berlin/Brandenburg OSM, DGM1, LoD2 and static VBB GTFS data to streamable BUVX regions."
    )
    parser.add_argument("--osm", type=Path, required=True, help="Geofabrik .osm.pbf or normalized EPSG:25833 GeoJSON")
    parser.add_argument("--bounds", type=Bounds.parse, required=True, metavar="XMIN,YMIN,XMAX,YMAX", help="clip bounds in meters, EPSG:25833")
    parser.add_argument("--gtfs", type=Path, required=True, help="local static VBB GTFS ZIP; no live feed is used")
    parser.add_argument("--output", type=Path, required=True, help="output directory (regions/, transit/, indexes and attribution)")
    parser.add_argument("--dgm-berlin", type=Path, action="append", default=[], help="Berlin ATKIS-DGM1 raster/ZIP or normalized XYZ; repeat for tiles")
    parser.add_argument("--dgm-brandenburg", type=Path, action="append", default=[], help="Brandenburg DGM1 raster/ZIP or normalized XYZ; repeat for tiles")
    parser.add_argument("--dem-xyz", type=Path, action="append", default=[], help="normalized XYZ from a custom source; pair with its license/attribution flags")
    parser.add_argument("--dem-xyz-license", help="required license identifier for custom --dem-xyz input")
    parser.add_argument("--dem-xyz-attribution", help="required attribution text for custom --dem-xyz input")
    parser.add_argument("--lod2-berlin", type=Path, action="append", default=[], help="Berlin LoD2 GML/ZIP or normalized EPSG:25833 GeoJSON; repeat for tiles")
    parser.add_argument("--lod2-brandenburg", type=Path, action="append", default=[], help="Brandenburg LoD2 GML/ZIP or normalized EPSG:25833 GeoJSON; repeat for tiles")
    parser.add_argument("--lod2-layer", default="buildings", help="OGR layer name for CityGML/GML inputs")
    parser.add_argument("--voxel-size", type=float, default=1.0, help="voxel size in meters (whole centimeters; default 1m)")
    parser.add_argument("--region-size", type=int, default=32, help="horizontal chunk edge in voxels (default 32)")
    parser.add_argument("--soil-depth", type=int, default=3, help="terrain thickness below each DGM surface, in voxels")
    parser.add_argument("--default-elevation", type=float, default=0.0, help="fallback elevation for DEM nodata cells, in meters")
    parser.add_argument("--max-building-height", type=float, default=256.0, help="cap for extruded building height in meters")
    parser.add_argument("--max-region-height", type=int, default=512, help="maximum vertical voxels per region; protects memory/disk")
    return parser.parse_args(argv)


def _require_input(path: Path, label: str) -> None:
    if not path.is_file():
        raise PipelineError(f"{label} input does not exist or is not a file: {path}")


def run_import(args: argparse.Namespace) -> dict[str, Any]:
    output_dir: Path = args.output
    if output_dir.is_symlink():
        raise PipelineError(f"output path must not be a symbolic link: {output_dir}")
    if output_dir.exists() and (not output_dir.is_dir() or any(output_dir.iterdir())):
        raise PipelineError(f"output directory must be new or empty: {output_dir}")
    input_paths = [args.osm, args.gtfs, *args.dgm_berlin, *args.dgm_brandenburg, *args.dem_xyz, *args.lod2_berlin, *args.lod2_brandenburg]
    for path in input_paths:
        _require_input(path, "source")
    if not (args.dgm_berlin or args.dgm_brandenburg or args.dem_xyz):
        raise PipelineError("provide at least one Berlin/Brandenburg DGM1 input or --dem-xyz")
    if not (args.lod2_berlin or args.lod2_brandenburg):
        raise PipelineError("provide at least one Berlin or Brandenburg LoD2 input")
    if not math.isfinite(args.default_elevation):
        raise PipelineError("default elevation must be finite")
    if args.dem_xyz and (not args.dem_xyz_license or not args.dem_xyz_attribution):
        raise PipelineError(
            "custom --dem-xyz inputs require --dem-xyz-license and --dem-xyz-attribution; "
            "prefer --dgm-berlin/--dgm-brandenburg when the source is one of those datasets"
        )

    builder = WorldBuilder(
        args.bounds,
        voxel_size_m=args.voxel_size,
        region_size=args.region_size,
        soil_depth=args.soil_depth,
        default_elevation_m=args.default_elevation,
        max_building_height_m=args.max_building_height,
        max_vertical_voxels=args.max_region_height,
    )
    output_dir.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(
        prefix="berlin-voxel-output-", dir=output_dir.parent
    ) as staging_root:
        staging_dir = Path(staging_root) / "complete"
        staging_dir.mkdir()
        with tempfile.TemporaryDirectory(prefix="berlin-voxel-geodata-") as temporary_name:
            temporary_dir = Path(temporary_name)
            dgm_paths = [*args.dgm_berlin, *args.dgm_brandenburg, *args.dem_xyz]
            for source_path in dgm_paths:
                for normalized_path in _prepare_dgm(source_path, temporary_dir, args.bounds):
                    for easting, northing, elevation in _iter_xyz(normalized_path):
                        builder.add_dem_sample(easting, northing, elevation)

            osm_paths = _prepare_osm(args.osm, temporary_dir, args.bounds)
            for source_path in osm_paths:
                for feature in _iter_geojson_features(source_path):
                    apply_vector_feature(
                        builder,
                        feature,
                        source="osm",
                        max_building_height_m=args.max_building_height,
                    )

            lod2_paths = [*args.lod2_berlin, *args.lod2_brandenburg]
            for source_path in lod2_paths:
                normalized_paths = _prepare_lod2(source_path, temporary_dir, args.bounds, args.lod2_layer)
                for normalized_path in normalized_paths:
                    for feature in _iter_geojson_features(normalized_path):
                        apply_vector_feature(
                            builder,
                            feature,
                            source="lod2",
                            max_building_height_m=args.max_building_height,
                        )

        # GTFS stations contribute voxels before regions are finalized. Every result stays
        # staged until all regions, sidecars, and attribution/index manifests are complete.
        transit_records = _read_gtfs(args.gtfs, builder, staging_dir)
        region_records = builder.write_regions(staging_dir / "regions")
        attribution_records = _attributions(args)
        for transit_record in transit_records:
            transit_path = staging_dir / str(transit_record["file"])
            transit_record["sha256"] = hashlib.sha256(transit_path.read_bytes()).hexdigest()
        world_identity = {
            "crs": EPSG,
            "bounds": args.bounds.as_dict(),
            "voxel_size_m": builder.voxel_size_m,
            "region_size_voxels": builder.region_size,
            "regions": [
                {
                    "region_x": record["region_x"],
                    "region_z": record["region_z"],
                    "height_voxels": record["height_voxels"],
                    "payload_crc32": record["payload_crc32"],
                }
                for record in region_records
            ],
            "transit_files": transit_records,
        }
        world_id = "buvx-" + hashlib.sha256(
            json.dumps(world_identity, sort_keys=True, separators=(",", ":")).encode("utf-8")
        ).hexdigest()[:24]
        _write_json(
            staging_dir / "attribution.json",
            {
                "schema_version": 1,
                "project": "Berlin/Brandenburg Voxel Open World Sandbox",
                "crs": EPSG,
                "sources": attribution_records,
                "notice": "Keep this attribution metadata with redistributed derived voxel regions. Respect ODbL share-alike and each source's terms.",
            },
        )
        manifest = {
            "format": "BUVX",
            "format_version": FORMAT_VERSION,
            "crs": EPSG,
            "axis_mapping": {"x": "easting", "z": "northing", "y": "height"},
            "voxel_size_m": builder.voxel_size_m,
            "region_size_voxels": builder.region_size,
            "bounds": args.bounds.as_dict(),
            "material_ids": MATERIAL_IDS,
            "region_files": region_records,
            "transit_files": transit_records,
            "attribution_file": "attribution.json",
            "world_id": world_id,
            "source_file_names": [path.name for path in input_paths],
            "feature_counts": builder.features_used,
            "dem_samples_in_bounds": builder.dem_samples,
        }
        _write_json(staging_dir / "region_index.json", manifest)
        if output_dir.exists():
            output_dir.rmdir()
        staging_dir.replace(output_dir)
    return manifest


def main(argv: list[str] | None = None) -> int:
    try:
        args = _parse_args(argv)
        manifest = run_import(args)
    except (PipelineError, OSError, zipfile.BadZipFile) as exc:
        print(f"geodata import failed: {exc}", file=sys.stderr)
        return 2
    print(
        f"Wrote {len(manifest['region_files'])} voxel regions and "
        f"{len(manifest['transit_files'])} transit sidecars to {args.output}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
