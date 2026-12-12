extends SceneTree

const DEMO_INDEX_PATH := "res://assets/demo_world/region_index.json"
const DEMO_REGION_PATH := "res://assets/demo_world/regions/r0_0.buvx"
const TEMP_ROOT_PREFIX := "user://imported-navigation-smoke"
const TEST_WORLD_ID := "imported-navigation-smoke-v1"

var _temp_root := ""
var _temp_save_directory := ""
var _world_scene: Node


func _initialize() -> void:
	_temp_root = (
		"%s-%d-%d" % [TEMP_ROOT_PREFIX, OS.get_process_id(), int(Time.get_unix_time_from_system())]
	)
	_temp_save_directory = _temp_root.path_join("saves")
	call_deferred("_run_smoke_test")


# gdlint: disable=max-returns
func _run_smoke_test() -> void:
	_remove_fixture()
	var fixture_result := _create_imported_fixture()
	if not bool(fixture_result.get("ok", false)):
		await _fail(str(fixture_result.get("error", "could not create imported-world fixture")))
		return
	var packed_scene := load("res://scenes/world.tscn") as PackedScene
	if packed_scene == null:
		await _fail("Could not load scenes/world.tscn.")
		return
	_world_scene = packed_scene.instantiate()
	var voxel_world := _world_scene.get_node("VoxelWorld") as VoxelWorld
	voxel_world.save_directory = _temp_save_directory
	root.get_node("WorldLaunchConfig").set("next_index_path", fixture_result["index_path"])
	root.add_child(_world_scene)
	await process_frame
	if not voxel_world.world_ready:
		await _fail("The imported-world fixture did not finish loading.")
		return
	var resident := _world_scene.get_node("Resident") as NpcAgent
	var clock := _world_scene.get_node("WorldClock") as WorldClock
	if resident == null or clock == null:
		await _fail("The imported-world resident or clock did not initialize.")
		return
	var region_coordinate := VoxelWorldData.region_for_world_position(
		voxel_world.world_index, resident.global_position
	)
	var resident_region: VoxelRegion = voxel_world.loaded_regions.get(region_coordinate)
	if resident_region == null:
		await _fail("The resident's imported voxel region is not streamed.")
		return
	if resident_region.get_node_or_null("ImportedVoxelNavigation") == null:
		await _fail("The imported world did not generate a bounded voxel navigation patch.")
		return
	var pinned_regions: Dictionary = voxel_world.get("_pinned_regions")
	if not pinned_regions.has(region_coordinate):
		await _fail("The imported resident's home region was not pinned while its route is active.")
		return

	var initial_position := resident.global_position
	clock.set_time_seconds(clock.day_length_seconds * 7.0 / 24.0)
	for _frame in range(90):
		await physics_frame
	if resident.current_activity != "wander" or resident.navigation_fallback:
		await _fail("The imported-world resident did not resolve its local patrol route.")
		return
	if resident.global_position.distance_to(initial_position) < 0.1:
		await _fail("The imported-world resident did not move along the voxel navigation patch.")
		return

	print(
		(
			"Imported-world navigation smoke passed: bounded voxel route, pinned home region, "
			+ "and NPC patrol movement."
		)
	)
	await _finish(0)


# gdlint: disable=max-returns
func _create_imported_fixture() -> Dictionary:
	var regions_path := _temp_root.path_join("regions")
	var directory_error := DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(regions_path)
	)
	if directory_error != OK and directory_error != ERR_ALREADY_EXISTS:
		return {"ok": false, "error": "could not create imported fixture directory"}
	var source_index := FileAccess.open(DEMO_INDEX_PATH, FileAccess.READ)
	if source_index == null:
		return {"ok": false, "error": "could not read the bundled demo index"}
	var index_value: Variant = JSON.parse_string(source_index.get_as_text())
	if typeof(index_value) != TYPE_DICTIONARY:
		return {"ok": false, "error": "the bundled demo index is not valid JSON"}
	var fixture_index: Dictionary = index_value
	fixture_index["world_id"] = TEST_WORLD_ID
	var index_path := _temp_root.path_join("region_index.json")
	var index_file := FileAccess.open(index_path, FileAccess.WRITE)
	if index_file == null:
		return {"ok": false, "error": "could not write the imported fixture index"}
	index_file.store_string(JSON.stringify(fixture_index, "\t"))
	index_file.close()
	var source_region_bytes := FileAccess.get_file_as_bytes(DEMO_REGION_PATH)
	if source_region_bytes.is_empty():
		return {"ok": false, "error": "could not read the bundled BUVX region"}
	var region_path := regions_path.path_join("r0_0.buvx")
	var region_file := FileAccess.open(region_path, FileAccess.WRITE)
	if region_file == null:
		return {"ok": false, "error": "could not write the imported fixture region"}
	region_file.store_buffer(source_region_bytes)
	region_file.close()
	return {"ok": true, "index_path": index_path}


func _fail(message: String) -> void:
	push_error(message)
	await _finish(1)


func _finish(exit_code: int) -> void:
	var launch_config := root.get_node_or_null("WorldLaunchConfig")
	if launch_config != null:
		launch_config.set("next_index_path", DEMO_INDEX_PATH)
	if _world_scene != null and is_instance_valid(_world_scene):
		_world_scene.set("_gameplay_save_enabled", false)
		_world_scene.set("_entity_save_enabled", false)
		_world_scene.queue_free()
	await process_frame
	_remove_fixture()
	quit(exit_code)


func _remove_fixture() -> void:
	var world_hash := TEST_WORLD_ID.sha256_text().substr(0, 24)
	var save_paths := [
		_temp_save_directory.path_join("world_%s.json" % world_hash),
		_temp_save_directory.path_join("gameplay_%s.json" % world_hash),
		_temp_save_directory.path_join("entities_%s.json" % world_hash),
	]
	for path_value in save_paths:
		var save_path := str(path_value)
		for suffix in ["", ".tmp", ".bak"]:
			var file_path := save_path + str(suffix)
			if FileAccess.file_exists(file_path):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(file_path))
	for file_path in [
		_temp_root.path_join("region_index.json"), _temp_root.path_join("regions/r0_0.buvx")
	]:
		if FileAccess.file_exists(file_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(file_path))
	for directory_path in [
		_temp_save_directory,
		_temp_root.path_join("regions"),
		_temp_root,
	]:
		var absolute_path := ProjectSettings.globalize_path(directory_path)
		if DirAccess.dir_exists_absolute(absolute_path):
			DirAccess.remove_absolute(absolute_path)
