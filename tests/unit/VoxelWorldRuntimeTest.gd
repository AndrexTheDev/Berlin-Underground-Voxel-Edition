class_name VoxelWorldRuntimeTest
extends GdUnitTestSuite

const TEST_SAVE_DIRECTORY := "user://tests/voxel_world_runtime"
const TEST_WORLD_ID := "demo-city-square-v1"

var _captured_voxel_edits: Array[Dictionary] = []


func test_loads_spawns_edits_and_restores_a_world() -> void:
	_clear_test_save()
	var world := _make_world()
	var load_result := world.load_world()
	assert_bool(bool(load_result.get("ok", false))).is_true()
	assert_bool(world.world_ready).is_true()
	assert_int(world.loaded_regions.size()).is_equal(1)

	var spawn_result := world.get_spawn_position()
	assert_bool(bool(spawn_result.get("ok", false))).is_true()
	var spawn_position: Vector3 = spawn_result["position"]
	assert_bool(spawn_position.y > 0.0).is_true()

	var region: VoxelRegion = world.loaded_regions[Vector2i.ZERO]
	assert_int(region.get_voxel_local(16, 2, 16)).is_equal(1)
	var edit_result := world.try_edit_voxel(Vector3(16.5, 2.5, 16.5), 0)
	assert_bool(bool(edit_result.get("ok", false))).is_true()
	assert_int(region.get_voxel_local(16, 2, 16)).is_equal(0)

	var reloaded_world := _make_world()
	var reload_result := reloaded_world.load_world()
	assert_bool(bool(reload_result.get("ok", false))).is_true()
	var reloaded_region: VoxelRegion = reloaded_world.loaded_regions[Vector2i.ZERO]
	assert_int(reloaded_region.get_voxel_local(16, 2, 16)).is_equal(0)
	_clear_test_save()


func test_committed_voxel_edits_emit_the_saved_cell_and_material_delta() -> void:
	_clear_test_save()
	var world := _make_world()
	assert_bool(bool(world.load_world().get("ok", false))).is_true()
	_captured_voxel_edits.clear()
	world.voxel_edit_committed.connect(_capture_voxel_edit)

	var edit_result := world.try_edit_voxel(Vector3(16.5, 2.5, 16.5), 0)
	assert_bool(bool(edit_result.get("ok", false))).is_true()
	assert_bool(FileAccess.file_exists(_test_save_path())).is_true()
	assert_int(_captured_voxel_edits.size()).is_equal(1)
	if _captured_voxel_edits.size() == 1:
		var committed_edit: Dictionary = _captured_voxel_edits[0]
		assert_bool(committed_edit["region_coordinate"] == Vector2i.ZERO).is_true()
		assert_bool(committed_edit["local_cell"] == Vector3i(16, 2, 16)).is_true()
		assert_int(int(committed_edit["previous_material"])).is_equal(1)
		assert_int(int(committed_edit["material_id"])).is_equal(0)

	var rejected_edit := world.try_edit_voxel(Vector3(16.5, 2.5, 16.5), 0)
	assert_bool(bool(rejected_edit.get("ok", true))).is_false()
	assert_int(_captured_voxel_edits.size()).is_equal(1)
	_clear_test_save()


func test_safe_spawn_search_supports_additional_world_entities() -> void:
	_clear_test_save()
	var world := _make_world()
	assert_bool(bool(world.load_world().get("ok", false))).is_true()
	var initial_spawn := world.get_spawn_position()
	assert_bool(bool(initial_spawn.get("ok", false))).is_true()
	var preferred_position: Vector3 = initial_spawn["position"] + Vector3(4.0, 0.0, 0.0)
	var nearby_spawn := world.get_safe_spawn_position(preferred_position, 2)
	assert_bool(bool(nearby_spawn.get("ok", false))).is_true()
	var safe_position: Vector3 = nearby_spawn["position"]
	assert_bool(world.get_voxel_at_world(safe_position - Vector3(0.0, 0.5, 0.0)) > 0).is_true()
	var invalid_clearance := world.get_safe_spawn_position(preferred_position, 0)
	assert_bool(bool(invalid_clearance.get("ok", true))).is_false()
	_clear_test_save()


func test_pinned_region_remains_streamed_until_released() -> void:
	_clear_test_save()
	var world := _make_world()
	assert_bool(bool(world.load_world().get("ok", false))).is_true()
	var coordinate := Vector2i.ZERO
	assert_bool(world.pin_region(coordinate)).is_true()
	assert_bool(world.pin_region(Vector2i(99, 99))).is_false()

	world.call("_update_streaming", Vector2i(100, 100))
	assert_bool(world.loaded_regions.has(coordinate)).is_true()
	assert_bool(world.unpin_region(coordinate)).is_true()
	world.call("_update_streaming", Vector2i(100, 100))
	assert_bool(world.loaded_regions.has(coordinate)).is_false()
	_clear_test_save()


func test_workbench_voxel_is_searchable_for_crafting_interactions() -> void:
	_clear_test_save()
	var world := _make_world()
	assert_bool(bool(world.load_world().get("ok", false))).is_true()
	var bench_position := Vector3(18.5, 5.5, 16.5)
	var place_result := world.try_edit_voxel(bench_position, ItemCatalog.WORKBENCH_MATERIAL_ID)
	assert_bool(bool(place_result.get("ok", false))).is_true()
	assert_int(world.get_voxel_at_world(bench_position)).is_equal(ItemCatalog.WORKBENCH_MATERIAL_ID)
	(
		assert_bool(
			world.has_material_nearby(
				Vector3(16.5, 4.0, 16.5), ItemCatalog.WORKBENCH_MATERIAL_ID, 3.0
			)
		)
		. is_true()
	)
	var remove_result := world.try_edit_voxel(bench_position, 0)
	assert_bool(bool(remove_result.get("ok", false))).is_true()
	(
		assert_bool(
			world.has_material_nearby(
				Vector3(16.5, 4.0, 16.5), ItemCatalog.WORKBENCH_MATERIAL_ID, 3.0
			)
		)
		. is_false()
	)
	_clear_test_save()


func test_corrupt_save_is_preserved_and_disables_edits() -> void:
	_clear_test_save()
	var make_directory_error := DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(TEST_SAVE_DIRECTORY)
	)
	assert_bool(make_directory_error == OK or make_directory_error == ERR_ALREADY_EXISTS).is_true()
	var path := _test_save_path()
	var corrupt_file := FileAccess.open(path, FileAccess.WRITE)
	assert_bool(corrupt_file != null).is_true()
	corrupt_file.store_string("this is not valid JSON")
	corrupt_file.close()

	var world := _make_world()
	var load_result := world.load_world()
	assert_bool(bool(load_result.get("ok", false))).is_true()
	assert_bool(world.save_writable).is_false()
	assert_str(str(load_result.get("warning", ""))).contains("preserved")
	var edit_result := world.try_edit_voxel(Vector3(16.5, 2.5, 16.5), 0)
	assert_bool(bool(edit_result.get("ok", true))).is_false()
	assert_str(str(edit_result.get("error", ""))).contains("disabled")

	var original_file := FileAccess.open(path, FileAccess.READ)
	assert_str(original_file.get_as_text()).is_equal("this is not valid JSON")
	_clear_test_save()


func _capture_voxel_edit(
	region_coordinate: Vector2i, local_cell: Vector3i, previous_material: int, material_id: int
) -> void:
	(
		_captured_voxel_edits
		. append(
			{
				"region_coordinate": region_coordinate,
				"local_cell": local_cell,
				"previous_material": previous_material,
				"material_id": material_id,
			}
		)
	)


func _make_world() -> VoxelWorld:
	var world := VoxelWorld.new()
	world.index_path = "res://assets/demo_world/region_index.json"
	world.save_directory = TEST_SAVE_DIRECTORY
	auto_free(world)
	if not world.is_inside_tree():
		add_child(world)
	return world


func _test_save_path() -> String:
	var save_hash := TEST_WORLD_ID.sha256_text().substr(0, 24)
	return TEST_SAVE_DIRECTORY.path_join("world_%s.json" % save_hash)


func _clear_test_save() -> void:
	var save_path := _test_save_path()
	for suffix in ["", ".tmp", ".bak"]:
		var path: String = save_path + str(suffix)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
