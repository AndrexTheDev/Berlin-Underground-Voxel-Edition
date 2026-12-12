class_name VoxelWorldData
extends RefCounted

## Validates a geodata import index and lazily decodes its listed BUVX regions.
## Region paths stay relative to the index and are constrained to `regions/*.buvx`.
const FORMAT_VERSION := 1
const EXPECTED_CRS := "EPSG:25833"
const MAX_INDEX_BYTES := 32 * 1024 * 1024
const MAX_REGION_COUNT := 250000
const MAX_WORLD_SPAN_VOXELS := 1048576.0
const MATERIAL_IDS := {
	"air": 0,
	"concrete": 1,
	"asphalt": 2,
	"brick": 3,
	"wood": 4,
	"glass": 5,
	"earth": 6,
	"water": 7,
}


static func load_index(index_path: String) -> Dictionary:
	if not FileAccess.file_exists(index_path):
		return _failure("world index does not exist: %s" % index_path)
	var file := FileAccess.open(index_path, FileAccess.READ)
	if file == null:
		return _failure("could not open world index: %s" % index_path)
	if file.get_length() <= 0 or file.get_length() > MAX_INDEX_BYTES:
		return _failure("world index size is outside the safe range")
	var parser := JSON.new()
	var parse_error := parser.parse(file.get_as_text())
	if parse_error != OK:
		return _failure(
			(
				"invalid world index JSON at line %d: %s"
				% [parser.get_error_line(), parser.get_error_message()]
			)
		)
	if typeof(parser.data) != TYPE_DICTIONARY:
		return _failure("world index root must be an object")
	return validate_index_data(parser.data, index_path)


static func validate_index_data(manifest: Dictionary, index_path: String) -> Dictionary:
	if str(manifest.get("format", "")) != "BUVX":
		return _failure("world index format must be BUVX")
	if int(manifest.get("format_version", -1)) != FORMAT_VERSION:
		return _failure("unsupported world index version")
	if str(manifest.get("crs", "")) != EXPECTED_CRS:
		return _failure("world index CRS must be %s" % EXPECTED_CRS)
	var axis_mapping: Variant = manifest.get("axis_mapping", {})
	if typeof(axis_mapping) != TYPE_DICTIONARY:
		return _failure("world index axis mapping is invalid")
	if (
		axis_mapping.get("x") != "easting"
		or axis_mapping.get("y") != "height"
		or axis_mapping.get("z") != "northing"
	):
		return _failure("world index axis mapping is not x=easting, y=height, z=northing")
	var material_ids: Variant = manifest.get("material_ids", {})
	if typeof(material_ids) != TYPE_DICTIONARY or material_ids.size() != MATERIAL_IDS.size():
		return _failure("world index material palette is invalid")
	for material_name in MATERIAL_IDS:
		if material_ids.get(material_name) != MATERIAL_IDS[material_name]:
			return _failure("world index material palette is incompatible")

	var voxel_size_value: Variant = manifest.get("voxel_size_m")
	if not _is_finite_number(voxel_size_value):
		return _failure("world index voxel size must be a finite positive number")
	var voxel_size_m := float(voxel_size_value)
	var voxel_size_cm := roundi(voxel_size_m * 100.0)
	if voxel_size_m <= 0.0 or voxel_size_cm < 1 or voxel_size_cm > 65535:
		return _failure("world index voxel size is outside the BUVX range")
	if absf(float(voxel_size_cm) / 100.0 - voxel_size_m) > 0.000001:
		return _failure("world index voxel size must use whole centimeters")

	var region_size_value: Variant = manifest.get("region_size_voxels")
	if not _is_integer(region_size_value):
		return _failure("world index region size must be an integer")
	var region_size := int(region_size_value)
	if region_size < 1 or region_size > 65535:
		return _failure("world index region size is outside the BUVX range")
	if region_size * region_size > VoxelRegionData.MAX_UNCOMPRESSED_BYTES:
		return _failure("world index region area exceeds the safe BUVX limit")

	var bounds: Variant = manifest.get("bounds", {})
	if typeof(bounds) != TYPE_DICTIONARY:
		return _failure("world index bounds must be an object")
	var min_easting: Variant = bounds.get("min_easting")
	var min_northing: Variant = bounds.get("min_northing")
	var max_easting: Variant = bounds.get("max_easting")
	var max_northing: Variant = bounds.get("max_northing")
	if (
		not _is_finite_number(min_easting)
		or not _is_finite_number(min_northing)
		or not _is_finite_number(max_easting)
		or not _is_finite_number(max_northing)
	):
		return _failure("world index bounds must contain four finite numbers")
	if float(min_easting) >= float(max_easting) or float(min_northing) >= float(max_northing):
		return _failure("world index bounds are empty or reversed")
	var max_world_span_m := voxel_size_m * MAX_WORLD_SPAN_VOXELS
	if (
		float(max_easting) - float(min_easting) > max_world_span_m
		or float(max_northing) - float(min_northing) > max_world_span_m
	):
		return _failure("world index bounds are too wide for safe single-precision coordinates")
	var region_world_size_m := float(region_size) * voxel_size_m
	var min_region_x := int(floor(float(min_easting) / region_world_size_m))
	var min_region_z := int(floor(float(min_northing) / region_world_size_m))
	var max_region_x := int(ceil(float(max_easting) / region_world_size_m)) - 1
	var max_region_z := int(ceil(float(max_northing) / region_world_size_m)) - 1

	var region_files: Variant = manifest.get("region_files", [])
	if (
		typeof(region_files) != TYPE_ARRAY
		or region_files.is_empty()
		or region_files.size() > MAX_REGION_COUNT
	):
		return _failure("world index must list a safe, non-empty region_files array")
	var region_lookup: Dictionary = {}
	var region_paths: Dictionary = {}
	var index_directory := index_path.get_base_dir()
	for record_value in region_files:
		if typeof(record_value) != TYPE_DICTIONARY:
			return _failure("world index contains a malformed region record")
		var record: Dictionary = record_value
		var file_value: Variant = record.get("file")
		var region_x_value: Variant = record.get("region_x")
		var region_z_value: Variant = record.get("region_z")
		if (
			typeof(file_value) != TYPE_STRING
			or not _is_integer(region_x_value)
			or not _is_integer(region_z_value)
		):
			return _failure("world index region record is missing its path or coordinates")
		var relative_path := str(file_value)
		if not _is_safe_region_path(relative_path):
			return _failure("world index contains an unsafe region path")
		var region_x := int(region_x_value)
		var region_z := int(region_z_value)
		if (
			region_x < -2147483648
			or region_x > 2147483647
			or region_z < -2147483648
			or region_z > 2147483647
		):
			return _failure("world index region coordinates are outside the BUVX range")
		if (
			region_x < min_region_x
			or region_x > max_region_x
			or region_z < min_region_z
			or region_z > max_region_z
		):
			return _failure("world index region coordinates are outside the requested bounds")
		for dimension_name in ["width_voxels", "depth_voxels", "height_voxels"]:
			if record.has(dimension_name):
				var dimension_value: Variant = record[dimension_name]
				if (
					not _is_integer(dimension_value)
					or int(dimension_value) < 1
					or int(dimension_value) > 65535
				):
					return _failure("world index region dimensions are invalid")
		if record.has("payload_crc32"):
			var checksum_value: Variant = record["payload_crc32"]
			if (
				not _is_integer(checksum_value)
				or int(checksum_value) < 0
				or int(checksum_value) > 4294967295
			):
				return _failure("world index region checksum is invalid")
		var coordinate := Vector2i(region_x, region_z)
		if region_lookup.has(coordinate):
			return _failure("world index contains duplicate region coordinates")
		if region_paths.has(relative_path):
			return _failure("world index lists one region file more than once")
		var normalized_record := record.duplicate(true)
		normalized_record["file"] = relative_path
		normalized_record["file_path"] = index_directory.path_join(relative_path)
		region_lookup[coordinate] = normalized_record
		region_paths[relative_path] = true

	var center_easting := (float(min_easting) + float(max_easting)) * 0.5
	var center_northing := (float(min_northing) + float(max_northing)) * 0.5
	var origin_region := Vector2i(
		int(floor(center_easting / region_world_size_m)),
		int(floor(center_northing / region_world_size_m))
	)
	var world_id := str(manifest.get("world_id", "")).strip_edges()
	if world_id.is_empty():
		world_id = index_path

	return {
		"ok": true,
		"manifest": manifest.duplicate(true),
		"index_path": index_path,
		"world_id": world_id,
		"voxel_size_m": voxel_size_m,
		"voxel_size_cm": voxel_size_cm,
		"region_size_voxels": region_size,
		"region_world_size_m": region_world_size_m,
		"bounds": bounds.duplicate(true),
		"origin_region": origin_region,
		"region_records": region_lookup,
	}


static func load_region(world_index: Dictionary, coordinate: Vector2i) -> Dictionary:
	if not bool(world_index.get("ok", false)):
		return _failure("cannot load a region from an invalid world index")
	var region_records: Dictionary = world_index.get("region_records", {})
	if not region_records.has(coordinate):
		return _failure(
			"region %d,%d is not listed in the world index" % [coordinate.x, coordinate.y]
		)
	var record: Dictionary = region_records[coordinate]
	var decoded := VoxelRegionData.load_file(str(record["file_path"]))
	if not bool(decoded.get("ok", false)):
		return decoded
	if int(decoded["region_x"]) != coordinate.x or int(decoded["region_z"]) != coordinate.y:
		return _failure("BUVX header coordinates do not match the world index")
	if int(decoded["voxel_size_cm"]) != int(world_index["voxel_size_cm"]):
		return _failure("BUVX region voxel size does not match the world index")
	if (
		int(decoded["width"]) != int(world_index["region_size_voxels"])
		or int(decoded["depth"]) != int(world_index["region_size_voxels"])
	):
		return _failure("BUVX region dimensions do not match the world index")
	if record.has("width_voxels") and int(record["width_voxels"]) != int(decoded["width"]):
		return _failure("BUVX width does not match its region record")
	if record.has("depth_voxels") and int(record["depth_voxels"]) != int(decoded["depth"]):
		return _failure("BUVX depth does not match its region record")
	if record.has("height_voxels") and int(record["height_voxels"]) != int(decoded["height"]):
		return _failure("BUVX height does not match its region record")
	if record.has("payload_crc32") and int(record["payload_crc32"]) != int(decoded["crc32"]):
		return _failure("BUVX checksum does not match its region record")
	decoded["record"] = record
	decoded["world_position"] = Vector3(
		(
			float(coordinate.x - Vector2i(world_index["origin_region"]).x)
			* float(world_index["region_world_size_m"])
		),
		0.0,
		(
			float(coordinate.y - Vector2i(world_index["origin_region"]).y)
			* float(world_index["region_world_size_m"])
		)
	)
	return decoded


static func region_for_world_position(world_index: Dictionary, world_position: Vector3) -> Vector2i:
	var region_world_size_m := float(world_index.get("region_world_size_m", 1.0))
	var origin_region: Vector2i = world_index.get("origin_region", Vector2i.ZERO)
	if region_world_size_m <= 0.0:
		return origin_region
	return (
		origin_region
		+ Vector2i(
			int(floor(world_position.x / region_world_size_m)),
			int(floor(world_position.z / region_world_size_m))
		)
	)


static func _is_safe_region_path(path: String) -> bool:
	if path.is_empty() or path.begins_with("/") or path.contains("\\") or path.contains(":"):
		return false
	if not path.begins_with("regions/") or not path.ends_with(".buvx"):
		return false
	for segment in path.split("/"):
		if segment.is_empty() or segment == "." or segment == "..":
			return false
	return true


static func _is_integer(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) != TYPE_FLOAT:
		return false
	var number := float(value)
	return is_finite(number) and absf(number) <= 9007199254740991.0 and number == floor(number)


static func _is_finite_number(value: Variant) -> bool:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		return false
	return is_finite(float(value))


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
