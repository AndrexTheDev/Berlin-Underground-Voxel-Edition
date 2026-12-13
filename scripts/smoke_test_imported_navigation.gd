extends SceneTree

const DEMO_INDEX_PATH := "res://assets/demo_world/region_index.json"
const DEMO_REGION_PATH := "res://assets/demo_world/regions/r0_0.buvx"
const TEMP_ROOT_PREFIX := "user://imported-navigation-smoke"
const TEST_WORLD_ID := "imported-navigation-smoke-v1"
const REGION_WIDTH := 32
const REGION_DEPTH := 32
const REGION_HEIGHT := 5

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
	var adjacent_coordinate := region_coordinate + Vector2i.RIGHT
	var adjacent_region: VoxelRegion = voxel_world.loaded_regions.get(adjacent_coordinate)
	if adjacent_region == null:
		await _fail("The imported resident's adjacent route region was not pinned and streamed.")
		return
	var pinned_regions: Dictionary = voxel_world.get("_pinned_regions")
	if not pinned_regions.has(region_coordinate) or not pinned_regions.has(adjacent_coordinate):
		await _fail(
			"The imported resident's route regions were not pinned while its route is active."
		)
		return
	var initial_navigation_region := (
		_world_scene.get("_imported_navigation_region") as NavigationRegion3D
	)
	var route_bounds_by_region: Dictionary = _world_scene.get(
		"_imported_navigation_bounds_by_region"
	)
	if initial_navigation_region == null or not route_bounds_by_region.has(adjacent_coordinate):
		await _fail("The imported resident's navigation patch did not span the adjacent region.")
		return

	var initial_polygon_count := initial_navigation_region.navigation_mesh.get_polygon_count()
	var edit_position := adjacent_region.to_global(Vector3(0.5, 3.5, 16.5))
	var edit_result := voxel_world.try_edit_voxel(
		edit_position, int(VoxelWorldData.MATERIAL_IDS["brick"])
	)
	if not bool(edit_result.get("ok", false)):
		await _fail("A committed adjacent-region voxel edit could not be saved.")
		return
	var refreshed_navigation_region := (
		_world_scene.get("_imported_navigation_region") as NavigationRegion3D
	)
	if (
		refreshed_navigation_region == null
		or refreshed_navigation_region == initial_navigation_region
		or refreshed_navigation_region.navigation_mesh.get_polygon_count() >= initial_polygon_count
	):
		await _fail("A committed voxel edit did not rebuild the multi-region patrol patch.")
		return
	var patrol_points: Array = resident.get("_patrol_points")
	if patrol_points.is_empty():
		await _fail("The rebuilt imported patrol did not keep a cross-region destination.")
		return
	var external_target: Vector3 = patrol_points[0]
	if external_target.x < adjacent_region.global_position.x:
		await _fail("The imported resident's patrol destination did not cross the region seam.")
		return

	resident.walk_speed = 4.0
	var initial_position := resident.global_position
	clock.set_time_seconds(clock.day_length_seconds * 7.0 / 24.0)
	var crossed_region_seam := false
	for _frame in range(600):
		await physics_frame
		if (
			VoxelWorldData.region_for_world_position(
				voxel_world.world_index, resident.global_position
			)
			== adjacent_coordinate
		):
			crossed_region_seam = true
			break
	if resident.current_activity != "wander" or resident.navigation_fallback:
		await _fail("The imported-world resident did not resolve its cross-region patrol route.")
		return
	if not crossed_region_seam:
		var navigation_agent := resident.get_node("NavigationAgent3D") as NavigationAgent3D
		var navigation_path := navigation_agent.get_current_navigation_path()
		var movement_diagnostics := {
			"start": str(initial_position),
			"end": str(resident.global_position),
			"target": str(external_target),
			"agent_target": str(navigation_agent.target_position),
			"path_size": navigation_path.size(),
			"path_index": navigation_agent.get_current_navigation_path_index(),
			"next_path_position": str(navigation_agent.get_next_path_position()),
			"target_reachable": navigation_agent.is_target_reachable(),
			"navigation_finished": navigation_agent.is_navigation_finished(),
			"velocity": str(resident.velocity),
			"on_floor": resident.is_on_floor(),
			"slide_collisions": resident.get_slide_collision_count(),
		}
		await _fail(
			(
				"The imported-world resident did not traverse the adjacent region seam. "
				+ "Movement diagnostics: %s" % str(movement_diagnostics)
			)
		)
		return
	if resident.global_position.distance_to(initial_position) < 0.1:
		await _fail("The imported-world resident did not move along the voxel navigation patch.")
		return

	print(
		(
			"Imported-world navigation smoke passed: cross-region voxel route, pinned "
			+ "neighbor region, edit-driven rebuild, and NPC patrol movement."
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
	var fixture_bounds: Dictionary = fixture_index.get("bounds", {})
	fixture_bounds["max_easting"] = 47.0
	fixture_index["bounds"] = fixture_bounds
	var adjacent_voxels := _make_flat_region_voxels()
	var adjacent_region_bytes := _encode_region(1, 0, adjacent_voxels)
	var adjacent_region_path := regions_path.path_join("r1_0.buvx")
	var adjacent_region_file := FileAccess.open(adjacent_region_path, FileAccess.WRITE)
	if adjacent_region_file == null:
		return {"ok": false, "error": "could not write the adjacent fixture region"}
	adjacent_region_file.store_buffer(adjacent_region_bytes)
	adjacent_region_file.close()
	var fixture_region_files: Array = fixture_index.get("region_files", [])
	(
		fixture_region_files
		. append(
			{
				"base_elevation_m": 0,
				"depth_voxels": REGION_DEPTH,
				"file": "regions/r1_0.buvx",
				"height_voxels": REGION_HEIGHT,
				"origin_easting_m": REGION_WIDTH,
				"origin_northing_m": 0,
				"payload_crc32": VoxelRegionData.crc32(adjacent_voxels),
				"region_x": 1,
				"region_z": 0,
				"stored_voxels": adjacent_voxels.size(),
				"width_voxels": REGION_WIDTH,
			}
		)
	)
	fixture_index["region_files"] = fixture_region_files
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


func _make_flat_region_voxels() -> PackedByteArray:
	var voxels := PackedByteArray()
	voxels.resize(REGION_WIDTH * REGION_DEPTH * REGION_HEIGHT)
	for z in range(REGION_DEPTH):
		for x in range(REGION_WIDTH):
			voxels[(z * REGION_WIDTH) + x] = int(VoxelWorldData.MATERIAL_IDS["earth"])
			voxels[(REGION_DEPTH * REGION_WIDTH) + (z * REGION_WIDTH) + x] = int(
				VoxelWorldData.MATERIAL_IDS["earth"]
			)
			voxels[(2 * REGION_DEPTH * REGION_WIDTH) + (z * REGION_WIDTH) + x] = int(
				VoxelWorldData.MATERIAL_IDS["concrete"]
			)
	return voxels


func _encode_region(region_x: int, region_z: int, voxels: PackedByteArray) -> PackedByteArray:
	var bytes := "BUVX".to_ascii_buffer()
	bytes.resize(VoxelRegionData.HEADER_BYTES)
	bytes.encode_u16(4, VoxelRegionData.FORMAT_VERSION)
	bytes.encode_u16(6, VoxelRegionData.FLAG_ZLIB)
	bytes.encode_s32(8, region_x)
	bytes.encode_s32(12, region_z)
	bytes.encode_s32(16, 0)
	bytes.encode_u16(20, 100)
	bytes.encode_u16(22, REGION_WIDTH)
	bytes.encode_u16(24, REGION_DEPTH)
	bytes.encode_u16(26, REGION_HEIGHT)
	bytes.encode_u32(28, voxels.size())
	bytes.encode_u32(32, VoxelRegionData.crc32(voxels))
	bytes.append_array(voxels.compress(FileAccess.COMPRESSION_DEFLATE))
	return bytes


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
		_temp_root.path_join("region_index.json"),
		_temp_root.path_join("regions/r0_0.buvx"),
		_temp_root.path_join("regions/r1_0.buvx"),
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
