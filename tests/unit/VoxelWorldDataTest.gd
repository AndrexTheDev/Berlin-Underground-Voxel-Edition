class_name VoxelWorldDataTest
extends GdUnitTestSuite

const WorldData = preload("res://src/world/voxel/voxel_world_data.gd")
const RegionFormat = preload("res://src/world/voxel/voxel_region_data.gd")


func test_loads_bundled_demo_index_and_region() -> void:
	var world_index := WorldData.load_index("res://assets/demo_world/region_index.json")
	assert_bool(bool(world_index.get("ok", false))).is_true()
	assert_str(str(world_index["world_id"])).is_equal("demo-city-square-v1")
	assert_bool(is_equal_approx(float(world_index["voxel_size_m"]), 1.0)).is_true()
	assert_int(int(world_index["region_size_voxels"])).is_equal(32)
	var origin_region: Vector2i = world_index["origin_region"]
	assert_int(origin_region.x).is_equal(0)
	assert_int(origin_region.y).is_equal(0)

	var region := WorldData.load_region(world_index, Vector2i.ZERO)
	assert_bool(bool(region.get("ok", false))).is_true()
	assert_int(int(region["width"])).is_equal(32)
	assert_int(int(region["depth"])).is_equal(32)
	assert_int(int(region["height"])).is_equal(10)
	assert_int(RegionFormat.voxel_at(region, 16, 2, 16)).is_equal(1)
	assert_int(RegionFormat.voxel_at(region, 4, 4, 5)).is_equal(3)
	assert_int(RegionFormat.voxel_at(region, 5, 5, 4)).is_equal(5)


func test_world_region_mapping_handles_negative_coordinates() -> void:
	var world_index := WorldData.load_index("res://assets/demo_world/region_index.json")
	assert_bool(bool(world_index.get("ok", false))).is_true()
	var coordinate := WorldData.region_for_world_position(world_index, Vector3(-0.01, 4.0, 32.01))
	assert_int(coordinate.x).is_equal(-1)
	assert_int(coordinate.y).is_equal(1)


func test_rejects_unsafe_paths_and_bad_bounds() -> void:
	var manifest := _valid_manifest()
	manifest["region_files"] = [{"file": "regions/../../escape.buvx", "region_x": 0, "region_z": 0}]
	var unsafe_result := WorldData.validate_index_data(manifest, "res://unused/region_index.json")
	assert_bool(bool(unsafe_result.get("ok", true))).is_false()
	assert_str(str(unsafe_result.get("error", ""))).contains("unsafe")

	manifest = _valid_manifest()
	manifest["bounds"]["max_easting"] = manifest["bounds"]["min_easting"]
	var bounds_result := WorldData.validate_index_data(manifest, "res://unused/region_index.json")
	assert_bool(bool(bounds_result.get("ok", true))).is_false()
	assert_str(str(bounds_result.get("error", ""))).contains("bounds")

	manifest = _valid_manifest()
	manifest["bounds"]["max_easting"] = 2000000.0
	var span_result := WorldData.validate_index_data(manifest, "res://unused/region_index.json")
	assert_bool(bool(span_result.get("ok", true))).is_false()
	assert_str(str(span_result.get("error", ""))).contains("too wide")


func test_rejects_duplicate_region_coordinates() -> void:
	var manifest := _valid_manifest()
	manifest["region_files"].append({"file": "regions/r0_1.buvx", "region_x": 0, "region_z": 0})
	var result := WorldData.validate_index_data(manifest, "res://unused/region_index.json")
	assert_bool(bool(result.get("ok", true))).is_false()
	assert_str(str(result.get("error", ""))).contains("duplicate")


func _valid_manifest() -> Dictionary:
	return {
		"format": "BUVX",
		"format_version": 1,
		"crs": "EPSG:25833",
		"axis_mapping": {"x": "easting", "y": "height", "z": "northing"},
		"material_ids":
		{
			"air": 0,
			"concrete": 1,
			"asphalt": 2,
			"brick": 3,
			"wood": 4,
			"glass": 5,
			"earth": 6,
			"water": 7,
		},
		"voxel_size_m": 1.0,
		"region_size_voxels": 32,
		"bounds":
		{
			"min_easting": 0.0,
			"min_northing": 0.0,
			"max_easting": 32.0,
			"max_northing": 32.0,
		},
		"region_files": [{"file": "regions/r0_0.buvx", "region_x": 0, "region_z": 0}],
	}
