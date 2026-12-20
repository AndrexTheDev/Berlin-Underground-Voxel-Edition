extends Node

signal finished(exit_code: int)

const EntitySaveStore = preload("res://src/gameplay/world_entity_save_store.gd")
const SpaceIds = preload("res://src/entities/world_space_ids.gd")
const TEST_SAVE_DIRECTORY := "user://smoke-test-saves"
const DEMO_INDEX_PATH := "res://assets/demo_world/region_index.json"
const DEMO_WORLD_ID := "demo-city-square-v1"

var _world_scene: Node


func _ready() -> void:
	print("Exported demo smoke runner started.")
	call_deferred("_run_smoke_test")


# gdlint: disable=max-returns
func _run_smoke_test() -> void:
	print("Loading the demo world for exported smoke checks.")
	_remove_test_save()
	var packed_scene := load("res://scenes/world.tscn") as PackedScene
	if packed_scene == null:
		_fail("Could not load scenes/world.tscn.")
		return
	_world_scene = packed_scene.instantiate()
	var world := _world_scene.get_node("VoxelWorld") as VoxelWorld
	world.save_directory = TEST_SAVE_DIRECTORY
	get_tree().root.get_node("WorldLaunchConfig").set("next_index_path", DEMO_INDEX_PATH)
	get_tree().root.add_child(_world_scene)
	await get_tree().process_frame
	print("Demo world scene initialized; checking exported resources and runtime state.")

	if not world.world_ready:
		var status_label := _world_scene.get_node("HUD").get("_status_label") as Label
		var startup_message := status_label.text if status_label != null else "no startup message"
		_fail("The world scene did not finish loading: %s" % startup_message)
		return
	if world.loaded_regions.is_empty():
		_fail("The demo world did not stream any BUVX regions.")
		return
	var demo_region: VoxelRegion = world.loaded_regions.get(Vector2i.ZERO)
	if demo_region == null:
		_fail("The demo world did not load its expected courtyard region.")
		return
	var brick_material_id := int(VoxelWorldData.MATERIAL_IDS["brick"])
	var glass_material_id := int(VoxelWorldData.MATERIAL_IDS["glass"])
	var roof_material_id := int(VoxelWorldData.MATERIAL_IDS["wood"])
	if (
		demo_region.get_voxel_local(7, 3, 7) != brick_material_id
		or demo_region.get_voxel_local(6, 3, 7) != 0
		or demo_region.get_voxel_local(6, 4, 7) != 0
		or demo_region.get_voxel_local(6, 5, 7) != brick_material_id
		or demo_region.get_voxel_local(6, 3, 6) != 0
		or demo_region.get_voxel_local(6, 3, 8) != 0
		or demo_region.get_voxel_local(22, 3, 10) != brick_material_id
		or demo_region.get_voxel_local(22, 4, 10) != glass_material_id
		or demo_region.get_voxel_local(24, 3, 10) != 0
		or demo_region.get_voxel_local(24, 3, 12) != 0
		or demo_region.get_voxel_local(25, 4, 12) != 0
		or demo_region.get_voxel_local(24, 5, 12) != brick_material_id
		or demo_region.get_voxel_local(23, 4, 12) != glass_material_id
		or demo_region.get_voxel_local(24, 3, 13) != 0
		or demo_region.get_voxel_local(24, 6, 10) != roof_material_id
	):
		_fail("The demo backroom or standalone kiosk geometry is invalid.")
		return
	var inventory := _world_scene.get("inventory") as InventoryState
	var clock := _world_scene.get_node("WorldClock") as WorldClock
	if inventory == null or inventory.count_item("workbench") != 1:
		_fail("The M2 starter inventory did not load its workbench.")
		return
	if clock == null or clock.formatted_time().is_empty():
		_fail("The in-world clock did not initialize.")
		return
	var registry := _world_scene.get_node("EntityRegistry") as EntityRegistry
	var resident := _world_scene.get_node("Resident") as NpcAgent
	var vehicle := _world_scene.get_node("Vehicle") as VehicleController
	var player := _world_scene.get_node("Player") as PlayerController
	if (
		registry == null
		or resident == null
		or vehicle == null
		or player == null
		or registry.registered_count() != 3
		or registry.resolve_entity("player:local") != player
		or registry.resolve_entity(resident.entity_id) != resident
		or registry.resolve_entity(vehicle.entity_id) != vehicle
	):
		_fail("The player, scheduled NPC, and vehicle did not register with stable identities.")
		return
	if world.get_voxel_at_world(resident.global_position - Vector3(0.0, 0.5, 0.0)) == 0:
		_fail("The resident NPC did not spawn on a safe walkable voxel surface.")
		return
	var initial_resident_position := resident.global_position
	clock.set_time_seconds(clock.day_length_seconds * 7.0 / 24.0)
	for _frame in range(60):
		await get_tree().physics_frame
	if resident.current_activity != "wander" or resident.navigation_fallback:
		_fail("The demo resident did not resolve its bounded street-patrol route.")
		return
	if resident.global_position.distance_to(initial_resident_position) < 0.1:
		_fail("The demo resident did not move along its scheduled patrol route.")
		return
	if not player.is_on_floor() or absf(player.global_position.y - 3.0) > 0.05:
		_fail("The player did not remain grounded on the voxel collision mesh.")
		return
	if vehicle.get_node("CollisionShape3D").get("shape") == null:
		_fail("The demo vehicle has no collision shape.")
		return
	var interior_router := _world_scene.get_node("CourtyardTransition") as InteriorTransitionRouter
	var exterior_marker := interior_router.get_node("FirstInteraction") as Marker3D
	player.global_transform = exterior_marker.global_transform
	_world_scene.call("_toggle_interior_transition")
	if player.current_space_id != SpaceIds.DEMO_COURTYARD:
		_fail("The player could not enter the save-safe courtyard space.")
		return
	var entity_save_path := str(_world_scene.get("_entity_save_path"))
	_world_scene.call("_save_entity_state")
	var interior_save := EntitySaveStore.load_state(entity_save_path, DEMO_WORLD_ID)
	var saved_player_state := _find_entity_state(interior_save.get("entities", []), "player:local")
	if (
		not bool(interior_save.get("ok", false))
		or saved_player_state.get("space_id") != SpaceIds.DEMO_COURTYARD
	):
		_fail("The player's interior identity was not persisted with its world save.")
		return
	player.current_space_id = SpaceIds.EXTERIOR
	var player_restore := registry.restore_serialized_entities(interior_save["entities"])
	if (
		not bool(player_restore.get("ok", false))
		or player.current_space_id != SpaceIds.DEMO_COURTYARD
	):
		_fail("The player's interior identity did not survive entity-state restoration.")
		return
	var backroom_router := _world_scene.get_node("BackroomTransition") as InteriorTransitionRouter
	var backroom_entry_marker := backroom_router.get_node("FirstInteraction") as Marker3D
	await get_tree().physics_frame
	var space_state := get_tree().root.get_world_3d().direct_space_state
	var floor_query := PhysicsRayQueryParameters3D.create(
		Vector3(6.5, 4.0, 6.5), Vector3(6.5, 2.0, 6.5), 1
	)
	var floor_hit := space_state.intersect_ray(floor_query)
	if (
		floor_hit.get("collider") != demo_region
		or not is_equal_approx(float(floor_hit.get("position", Vector3.ZERO).y), 3.0)
	):
		_fail("The backroom floor collision mesh did not expose its upper surface.")
		return
	var solid_divider_query := PhysicsRayQueryParameters3D.create(
		Vector3(7.5, 3.5, 6.5), Vector3(7.5, 3.5, 7.5), 1
	)
	if space_state.intersect_ray(solid_divider_query).get("collider") != demo_region:
		_fail("The backroom brick divider is missing its collision surface.")
		return
	var doorway_query := PhysicsRayQueryParameters3D.create(
		Vector3(6.5, 3.5, 6.5), Vector3(6.5, 3.5, 8.5), 1
	)
	if not space_state.intersect_ray(doorway_query).is_empty():
		_fail("The backroom doorway opening is blocked by collision geometry.")
		return
	var kiosk_wall_query := PhysicsRayQueryParameters3D.create(
		Vector3(21.5, 3.5, 10.5), Vector3(23.5, 3.5, 10.5), 1
	)
	if space_state.intersect_ray(kiosk_wall_query).get("collider") != demo_region:
		_fail("The standalone kiosk is missing its physical brick wall.")
		return
	var kiosk_doorway_query := PhysicsRayQueryParameters3D.create(
		Vector3(24.5, 3.5, 11.5), Vector3(24.5, 3.5, 12.5), 1
	)
	if not space_state.intersect_ray(kiosk_doorway_query).is_empty():
		_fail("The standalone kiosk doorway is blocked by collision geometry.")
		return
	player.global_position = Vector3(6.5, 3.0, 6.25)
	player.rotation = Vector3.ZERO
	player.camera.rotation = Vector3.ZERO
	player.velocity = Vector3.ZERO
	# Headless mode cannot capture the pointer, so test the live body against collision directly.
	player.set_physics_process(false)
	await get_tree().physics_frame
	var doorway_entry_collision := player.move_and_collide(Vector3(0.0, 0.0, 2.5))
	if (
		doorway_entry_collision != null
		or player.global_position.distance_to(Vector3(6.5, 3.0, 8.75)) > 0.05
	):
		_fail(
			(
				"The player collision body could not physically pass into the backroom doorway: %s (%s)"
				% [player.global_position, doorway_entry_collision]
			)
		)
		return
	var doorway_return_collision := player.move_and_collide(Vector3(0.0, 0.0, -2.5))
	if (
		doorway_return_collision != null
		or player.global_position.distance_to(Vector3(6.5, 3.0, 6.25)) > 0.05
	):
		_fail(
			(
				"The player collision body could not physically return through the backroom doorway: %s (%s)"
				% [player.global_position, doorway_return_collision]
			)
		)
		return
	player.set_physics_process(true)
	player.global_transform = backroom_entry_marker.global_transform
	_world_scene.call("_toggle_interior_transition")
	if player.current_space_id != SpaceIds.DEMO_BACKROOM:
		_fail("The player could not enter the demo backroom.")
		return
	_world_scene.call("_save_entity_state")
	var backroom_save := EntitySaveStore.load_state(entity_save_path, DEMO_WORLD_ID)
	var backroom_player_state := _find_entity_state(
		backroom_save.get("entities", []), "player:local"
	)
	if (
		not bool(backroom_save.get("ok", false))
		or backroom_player_state.get("space_id") != SpaceIds.DEMO_BACKROOM
	):
		_fail("The second interior identity was not persisted with the player.")
		return
	player.current_space_id = SpaceIds.DEMO_COURTYARD
	var backroom_restore := registry.restore_serialized_entities(backroom_save["entities"])
	if (
		not bool(backroom_restore.get("ok", false))
		or player.current_space_id != SpaceIds.DEMO_BACKROOM
	):
		_fail("The second interior identity did not survive entity-state restoration.")
		return
	_world_scene.call("_toggle_interior_transition")
	if player.current_space_id != SpaceIds.DEMO_COURTYARD:
		_fail("The player could not safely return from the demo backroom.")
		return
	_world_scene.call("_toggle_interior_transition")
	if player.current_space_id != SpaceIds.EXTERIOR:
		_fail("The player could not leave the courtyard space safely.")
		return

	# This is physics-only capsule traversal, not a keyboard-input or desktop UX check.
	player.global_position = Vector3(24.5, 3.0, 13.25)
	player.velocity = Vector3.ZERO
	player.set_physics_process(false)
	await get_tree().physics_frame
	var kiosk_entry_collision := player.move_and_collide(Vector3(0.0, 0.0, -3.0))
	if (
		kiosk_entry_collision != null
		or player.global_position.distance_to(Vector3(24.5, 3.0, 10.25)) > 0.05
	):
		player.set_physics_process(true)
		_fail(
			(
				"The player collision body could not pass through the standalone kiosk doorway: %s (%s)"
				% [player.global_position, kiosk_entry_collision]
			)
		)
		return
	var kiosk_return_collision := player.move_and_collide(Vector3(0.0, 0.0, 3.0))
	player.set_physics_process(true)
	if (
		kiosk_return_collision != null
		or player.global_position.distance_to(Vector3(24.5, 3.0, 13.25)) > 0.05
	):
		_fail(
			(
				"The player collision body could not return through the standalone kiosk doorway: %s (%s)"
				% [player.global_position, kiosk_return_collision]
			)
		)
		return

	var kiosk_router := _world_scene.get_node("KioskTransition") as InteriorTransitionRouter
	var kiosk_entry_marker := kiosk_router.get_node("FirstInteraction") as Marker3D
	player.global_transform = kiosk_entry_marker.global_transform
	_world_scene.call("_toggle_interior_transition")
	if player.current_space_id != SpaceIds.DEMO_KIOSK:
		_fail("The player could not enter the standalone demo kiosk.")
		return
	var kiosk_saved_position := player.global_position
	_world_scene.call("_save_entity_state")
	var kiosk_save := EntitySaveStore.load_state(entity_save_path, DEMO_WORLD_ID)
	var kiosk_player_state := _find_entity_state(kiosk_save.get("entities", []), "player:local")
	if (
		not bool(kiosk_save.get("ok", false))
		or kiosk_player_state.get("space_id") != SpaceIds.DEMO_KIOSK
	):
		_fail("The standalone kiosk identity was not persisted with the player.")
		return
	player.current_space_id = SpaceIds.EXTERIOR
	player.global_position = Vector3.ZERO
	var kiosk_restore := registry.restore_serialized_entities(kiosk_save["entities"])
	if (
		not bool(kiosk_restore.get("ok", false))
		or player.current_space_id != SpaceIds.DEMO_KIOSK
		or player.global_position.distance_to(kiosk_saved_position) > 0.05
	):
		_fail("The standalone kiosk identity and transform did not survive save restoration.")
		return
	_world_scene.call("_toggle_interior_transition")
	if player.current_space_id != SpaceIds.EXTERIOR:
		_fail("The player could not safely leave the standalone kiosk.")
		return
	_world_scene.call("_save_entity_state")
	player.global_position = vehicle.global_position
	if not bool(vehicle.try_enter_driver(player).get("ok", false)):
		_fail("The player could not enter the nearby demo vehicle.")
		return
	if not bool(vehicle.try_exit_driver().get("ok", false)) or player.get_parent() != _world_scene:
		_fail("The player could not safely exit the demo vehicle.")
		return
	var entity_save := EntitySaveStore.load_state(entity_save_path, DEMO_WORLD_ID)
	var final_saved_player_state := _find_entity_state(
		entity_save.get("entities", []), "player:local"
	)
	if (
		not bool(entity_save.get("ok", false))
		or entity_save["entities"].size() != 3
		or final_saved_player_state.get("space_id") != SpaceIds.EXTERIOR
	):
		_fail("The player, NPC, and vehicle state were not persisted with stable spaces.")
		return
	var spawn_result := world.get_spawn_position()
	if not bool(spawn_result.get("ok", false)):
		_fail("The demo world has no safe spawn: %s" % spawn_result.get("error", "unknown error"))
		return
	var workbench_position := Vector3(18.5, 10.5, 16.5)
	var workbench_edit := world.try_edit_voxel(
		workbench_position, ItemCatalog.WORKBENCH_MATERIAL_ID
	)
	if not bool(workbench_edit.get("ok", false)):
		_fail("The demo world could not place a runtime workbench.")
		return
	if not world.has_material_nearby(workbench_position, ItemCatalog.WORKBENCH_MATERIAL_ID, 1.0):
		_fail("The runtime workbench is not discoverable by the nearby-interaction query.")
		return
	var workbench_remove := world.try_edit_voxel(workbench_position, 0)
	if not bool(workbench_remove.get("ok", false)):
		_fail("The demo workbench could not be removed again.")
		return
	if demo_region.mesh_instance.mesh == null or demo_region.collision_shape.shape == null:
		_fail("The demo region has no generated render mesh or collision.")
		return

	var edit_result := world.try_edit_voxel(Vector3(16.5, 2.5, 16.5), 0)
	if not bool(edit_result.get("ok", false)):
		_fail(
			(
				"The demo voxel could not be removed and saved: %s"
				% edit_result.get("error", "unknown error")
			)
		)
		return
	if demo_region.get_voxel_local(16, 2, 16) != 0:
		_fail("The edited demo voxel did not update the live region.")
		return

	var verifier := VoxelWorld.new()
	verifier.index_path = "res://assets/demo_world/region_index.json"
	verifier.save_directory = TEST_SAVE_DIRECTORY
	get_tree().root.add_child(verifier)
	var reload_result := verifier.load_world()
	if not bool(reload_result.get("ok", false)):
		_fail("The demo world could not reload: %s" % reload_result.get("error", "unknown error"))
		return
	var reloaded_region: VoxelRegion = verifier.loaded_regions.get(Vector2i.ZERO)
	if reloaded_region == null or reloaded_region.get_voxel_local(16, 2, 16) != 0:
		_fail("The saved voxel edit did not survive a world reload.")
		return

	print(
		(
			"Playable-world smoke passed: BUVX, spawn/mesh/collision, "
			+ "M2 crafting/clock, M3 NPC patrol, courtyard/backroom/kiosk transitions, "
			+ "and bidirectional physical backroom/kiosk passage, "
			+ "vehicle handoff/save, and edit persistence."
		)
	)
	verifier.queue_free()
	_finish(0)


func _find_entity_state(entities_value: Variant, entity_id: String) -> Dictionary:
	var result: Dictionary = {}
	if typeof(entities_value) == TYPE_ARRAY:
		for entity_value in entities_value:
			if typeof(entity_value) != TYPE_DICTIONARY:
				continue
			var entity_record: Dictionary = entity_value
			if str(entity_record.get("entity_id", "")) != entity_id:
				continue
			var state: Variant = entity_record.get("state", {})
			if typeof(state) == TYPE_DICTIONARY:
				result = state
				break
	return result


func _fail(message: String) -> void:
	push_error(message)
	_finish(1)


func _finish(exit_code: int) -> void:
	if _world_scene != null and is_instance_valid(_world_scene):
		_world_scene.set("_gameplay_save_enabled", false)
		_world_scene.set("_entity_save_enabled", false)
		_world_scene.queue_free()
	_remove_test_save()
	finished.emit(exit_code)
	queue_free()


func _remove_test_save() -> void:
	var save_hash := DEMO_WORLD_ID.sha256_text().substr(0, 24)
	var paths := [
		TEST_SAVE_DIRECTORY.path_join("world_%s.json" % save_hash),
		TEST_SAVE_DIRECTORY.path_join("gameplay_%s.json" % save_hash),
		TEST_SAVE_DIRECTORY.path_join("entities_%s.json" % save_hash),
	]
	for save_path in paths:
		for suffix in ["", ".tmp", ".bak"]:
			var path: String = str(save_path) + str(suffix)
			if FileAccess.file_exists(path):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
