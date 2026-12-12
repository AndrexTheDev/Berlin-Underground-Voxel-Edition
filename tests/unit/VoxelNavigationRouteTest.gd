class_name VoxelNavigationRouteTest
extends GdUnitTestSuite

const NavigationRoute = preload("res://src/entities/voxel_navigation_route.gd")
const ResidentScene = preload("res://scenes/npc.tscn")
const ClockScript = preload("res://src/gameplay/world_clock.gd")
const REGION_WIDTH := 16
const REGION_DEPTH := 16
const REGION_HEIGHT := 5


func test_flat_voxel_ground_generates_a_bounded_navigation_patch() -> void:
	var region := _make_flat_region()
	auto_free(region)
	add_child(region)
	var center := Vector3(8.5, 2.0, 8.5)
	var result := NavigationRoute.create_patch(region, center)
	assert_bool(bool(result.get("ok", false))).is_true()
	assert_int(int(result.get("walkable_cell_count", 0))).is_equal(169)
	assert_bool(float(result.get("path_distance_m", 0.0)) >= 2.0).is_true()
	assert_bool(result.get("cell_bounds", Rect2i()) == Rect2i(2, 2, 13, 13)).is_true()
	var navigation_region := result.get("navigation_region") as NavigationRegion3D
	assert_bool(navigation_region != null).is_true()
	if navigation_region == null:
		return
	auto_free(navigation_region)
	assert_int(navigation_region.navigation_mesh.get_polygon_count()).is_equal(169)
	var patrol_points: Array = result.get("patrol_points", [])
	assert_int(patrol_points.size()).is_equal(2)
	if patrol_points.size() != 2:
		return
	var target_point: Vector3 = patrol_points[0]
	var start_point: Vector3 = patrol_points[1]
	assert_bool(start_point.is_equal_approx(center)).is_true()
	assert_bool(target_point.distance_to(center) >= 2.0).is_true()


func test_multiregion_patch_connects_adjacent_voxel_regions() -> void:
	var home_region := _make_flat_region(Vector2i.ZERO)
	var adjacent_region := _make_flat_region(Vector2i(1, 0))
	auto_free(home_region)
	auto_free(adjacent_region)
	home_region.position = Vector3.ZERO
	adjacent_region.position = Vector3(REGION_WIDTH, 0.0, 0.0)
	add_child(home_region)
	add_child(adjacent_region)
	var center := Vector3(REGION_WIDTH - 0.5, 2.0, 8.5)
	var regions := {Vector2i.ZERO: home_region, Vector2i(1, 0): adjacent_region}
	var required_regions := NavigationRoute.required_region_coordinates(home_region, center)
	assert_int(required_regions.size()).is_equal(9)

	var result := NavigationRoute.create_multiregion_patch(regions, Vector2i.ZERO, center)
	assert_bool(bool(result.get("ok", false))).is_true()
	assert_int(int(result.get("walkable_cell_count", 0))).is_equal(512)
	assert_int(int(result.get("region_count", 0))).is_equal(2)
	assert_bool(float(result.get("path_distance_m", 0.0)) > float(REGION_WIDTH)).is_true()
	var bounds_by_region: Dictionary = result.get("cell_bounds_by_region", {})
	assert_bool(bounds_by_region.has(Vector2i.ZERO)).is_true()
	assert_bool(bounds_by_region.has(Vector2i(1, 0))).is_true()
	var navigation_region := result.get("navigation_region") as NavigationRegion3D
	assert_bool(navigation_region != null).is_true()
	if navigation_region == null:
		return
	auto_free(navigation_region)
	assert_int(navigation_region.navigation_mesh.get_polygon_count()).is_equal(512)
	var patrol_points: Array = result.get("patrol_points", [])
	assert_int(patrol_points.size()).is_equal(2)
	if patrol_points.size() == 2:
		var farthest_point: Vector3 = patrol_points[0]
		assert_bool(farthest_point.x >= REGION_WIDTH).is_true()


func test_water_and_unclimbable_voxels_do_not_join_the_patrol_patch() -> void:
	var region := _make_flat_region()
	auto_free(region)
	add_child(region)
	region.voxels[_voxel_index(7, 1, 8)] = VoxelWorldData.MATERIAL_IDS["water"]
	region.voxels[_voxel_index(9, 2, 8)] = VoxelWorldData.MATERIAL_IDS["brick"]
	var result := NavigationRoute.create_patch(region, Vector3(8.5, 2.0, 8.5))
	assert_bool(bool(result.get("ok", false))).is_true()
	assert_int(int(result.get("walkable_cell_count", 0))).is_equal(167)
	var navigation_region := result.get("navigation_region") as NavigationRegion3D
	assert_bool(navigation_region != null).is_true()
	if navigation_region == null:
		return
	auto_free(navigation_region)
	assert_int(navigation_region.navigation_mesh.get_polygon_count()).is_equal(167)


func test_npc_follows_a_navigation_path_built_from_voxel_columns() -> void:
	var region := _make_flat_region()
	auto_free(region)
	add_child(region)
	var result := NavigationRoute.create_patch(region, Vector3(8.5, 2.0, 8.5))
	assert_bool(bool(result.get("ok", false))).is_true()
	var navigation_region := result.get("navigation_region") as NavigationRegion3D
	assert_bool(navigation_region != null).is_true()
	if navigation_region == null:
		return
	region.add_child(navigation_region)
	var patrol_points: Array[Vector3] = result.get("patrol_points", [])
	assert_int(patrol_points.size()).is_equal(2)
	if patrol_points.size() != 2:
		return
	var resident := ResidentScene.instantiate() as NpcAgent
	var clock := ClockScript.new() as WorldClock
	auto_free(resident)
	auto_free(clock)
	add_child(clock)
	add_child(resident)
	resident.global_position = patrol_points[1]
	assert_bool(resident.set_patrol_points(patrol_points)).is_true()
	resident.configure_clock(clock)
	clock.set_time_seconds(clock.day_length_seconds * 7.0 / 24.0)
	var initial_position := resident.global_position
	for _frame in range(60):
		await get_tree().physics_frame
	assert_str(resident.current_activity).is_equal("wander")
	assert_bool(resident.navigation_fallback).is_false()
	assert_bool(resident.global_position.distance_to(initial_position) >= 0.1).is_true()


func test_spawn_and_ceiling_validation_preserve_idle_fallback() -> void:
	var region := _make_flat_region()
	auto_free(region)
	add_child(region)
	region.voxels[_voxel_index(8, 1, 8)] = VoxelWorldData.MATERIAL_IDS["water"]
	var wet_spawn := NavigationRoute.create_patch(region, Vector3(8.5, 2.0, 8.5))
	assert_bool(bool(wet_spawn.get("ok", true))).is_false()

	region.voxels[_voxel_index(8, 1, 8)] = VoxelWorldData.MATERIAL_IDS["concrete"]
	region.voxels[_voxel_index(8, 2, 8)] = VoxelWorldData.MATERIAL_IDS["brick"]
	var obstructed_spawn := NavigationRoute.create_patch(region, Vector3(8.5, 2.0, 8.5))
	assert_bool(bool(obstructed_spawn.get("ok", true))).is_false()


func _make_flat_region(coordinate: Vector2i = Vector2i.ZERO) -> VoxelRegion:
	var voxels := PackedByteArray()
	voxels.resize(REGION_WIDTH * REGION_DEPTH * REGION_HEIGHT)
	for z in range(REGION_DEPTH):
		for x in range(REGION_WIDTH):
			voxels[_voxel_index(x, 0, z)] = VoxelWorldData.MATERIAL_IDS["earth"]
			voxels[_voxel_index(x, 1, z)] = VoxelWorldData.MATERIAL_IDS["concrete"]
	var region := VoxelRegion.new()
	(
		region
		. configure(
			{
				"width": REGION_WIDTH,
				"depth": REGION_DEPTH,
				"base_y": 0,
				"height": REGION_HEIGHT,
				"voxels": voxels,
			},
			null,
			coordinate,
			coordinate,
			1.0
		)
	)
	return region


func _voxel_index(x: int, y: int, z: int) -> int:
	return (y * REGION_DEPTH + z) * REGION_WIDTH + x
