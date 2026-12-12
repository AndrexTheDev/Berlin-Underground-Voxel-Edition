class_name VoxelRegionTest
extends GdUnitTestSuite

const WorldData = preload("res://src/world/voxel/voxel_world_data.gd")
const Region = preload("res://src/world/voxel/voxel_region.gd")


func test_region_mesh_and_safe_spawn_are_created() -> void:
	var world_index := WorldData.load_index("res://assets/demo_world/region_index.json")
	var decoded := WorldData.load_region(world_index, Vector2i.ZERO)
	var region := auto_free(Region.new()) as VoxelRegion
	region.configure(decoded, null, Vector2i.ZERO, Vector2i.ZERO, 1.0)
	var spawn := region.find_spawn_position(16, 16)
	assert_bool(bool(spawn.get("ok", false))).is_true()
	assert_float(float(spawn["local_position"].y)).is_equal(3.0)
	assert_bool(region.mesh_instance.mesh != null).is_true()
	assert_bool(region.collision_shape.shape != null).is_true()


func test_editing_can_extend_a_region_upward_and_downward() -> void:
	var world_index := WorldData.load_index("res://assets/demo_world/region_index.json")
	var decoded := WorldData.load_region(world_index, Vector2i.ZERO)
	var region := auto_free(Region.new()) as VoxelRegion
	region.configure(decoded, null, Vector2i.ZERO, Vector2i.ZERO, 1.0)
	assert_bool(region.set_voxel_local(0, 10, 0, 1)).is_true()
	assert_int(region.get_voxel_local(0, 10, 0)).is_equal(1)
	assert_bool(region.set_voxel_local(0, -1, 0, 2)).is_true()
	assert_int(region.base_y).is_equal(-1)
	assert_int(region.get_voxel_local(0, -1, 0)).is_equal(2)


func test_rejects_edit_outside_horizontal_bounds_or_height_budget() -> void:
	var world_index := WorldData.load_index("res://assets/demo_world/region_index.json")
	var decoded := WorldData.load_region(world_index, Vector2i.ZERO)
	var region := auto_free(Region.new()) as VoxelRegion
	region.configure(decoded, null, Vector2i.ZERO, Vector2i.ZERO, 1.0)
	assert_bool(region.set_voxel_local(32, 3, 0, 1)).is_false()
	assert_bool(region.set_voxel_local(0, 512, 0, 1)).is_false()
