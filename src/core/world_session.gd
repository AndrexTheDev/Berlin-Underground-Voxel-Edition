extends Node3D

const GameplaySaveStoreScript = preload("res://src/gameplay/gameplay_save_store.gd")
const EntitySaveStoreScript = preload("res://src/gameplay/world_entity_save_store.gd")
const DemoNavigationRouteScript = preload("res://src/entities/demo_navigation_route.gd")
const VoxelNavigationRouteScript = preload("res://src/entities/voxel_navigation_route.gd")
const WorldSpaceIdsScript = preload("res://src/entities/world_space_ids.gd")
const DEMO_WORLD_ID := "demo-city-square-v1"
const AUTO_SAVE_INTERVAL_SECONDS := 15.0

var inventory: InventoryState
var _gameplay_save_path := ""
var _entity_save_path := ""
var _world_id := ""
var _gameplay_save_enabled := false
var _entity_save_enabled := false
var _entity_state_found := false
var _session_ready := false
var _auto_save_elapsed := 0.0
var _imported_navigation_coordinate := Vector2i(2147483647, 2147483647)
var _imported_navigation_home_position := Vector3.ZERO
var _imported_navigation_pinned_regions: Array[Vector2i] = []
var _imported_navigation_bounds_by_region: Dictionary = {}
var _imported_navigation_region: NavigationRegion3D

@onready var voxel_world: VoxelWorld = $VoxelWorld
@onready var player: PlayerController = $Player
@onready var hud: GameHUD = $HUD
@onready var world_clock: WorldClock = $WorldClock
@onready var world_environment: WorldEnvironment = $WorldEnvironment
@onready var sun: DirectionalLight3D = $Sun
@onready var entity_registry: EntityRegistry = $EntityRegistry
@onready var resident: NpcAgent = $Resident
@onready var vehicle: VehicleController = $Vehicle
@onready var interior_router: InteriorTransitionRouter = $CourtyardTransition
@onready var backroom_router: InteriorTransitionRouter = $BackroomTransition
@onready var kiosk_router: InteriorTransitionRouter = $KioskTransition


func _ready() -> void:
	InputActions.ensure_defaults()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	voxel_world.index_path = WorldLaunchConfig.consume_index_path()
	voxel_world.world_status.connect(hud.show_message)
	var load_result := voxel_world.load_world()
	if not bool(load_result.get("ok", false)):
		player.set_physics_process(false)
		player.get_node("VoxelInteractor").set_process(false)
		world_clock.set_paused(true)
		hud.show_error(
			"World could not be loaded: %s" % str(load_result.get("error", "unknown error"))
		)
		return
	voxel_world.voxel_edit_committed.connect(_on_voxel_edit_committed)
	var spawn_result := voxel_world.get_spawn_position()
	if not bool(spawn_result.get("ok", false)):
		player.set_physics_process(false)
		player.get_node("VoxelInteractor").set_process(false)
		world_clock.set_paused(true)
		hud.show_error(
			"No safe starting point: %s" % str(spawn_result.get("error", "unknown error"))
		)
		return
	_world_id = str(voxel_world.world_index["world_id"])
	interior_router.enabled = _world_id == DEMO_WORLD_ID
	backroom_router.enabled = _world_id == DEMO_WORLD_ID
	kiosk_router.enabled = _world_id == DEMO_WORLD_ID
	_gameplay_save_path = _make_gameplay_save_path(_world_id)
	_entity_save_path = _make_entity_save_path(_world_id)
	inventory = InventoryState.new()
	var saved_state := GameplaySaveStoreScript.load_state(_gameplay_save_path, _world_id)
	if not bool(saved_state.get("ok", false)):
		_gameplay_save_enabled = false
		inventory.seed_starter_kit()
		hud.show_message(
			(
				"Player save was preserved but not loaded: %s. Current inventory is temporary."
				% str(saved_state.get("error", "invalid save"))
			),
			true
		)
	else:
		_gameplay_save_enabled = true
		if bool(saved_state.get("found", false)):
			var inventory_result := inventory.load_serialized(saved_state["inventory"])
			if not bool(inventory_result.get("ok", false)):
				_gameplay_save_enabled = false
				inventory.seed_starter_kit()
				hud.show_message(
					(
						"Player inventory was rejected: %s. Current inventory is temporary."
						% str(inventory_result.get("error", "invalid inventory"))
					),
					true
				)
			else:
				world_clock.set_time_seconds(float(saved_state["game_time_seconds"]))
				world_clock.set_time_scale_index(int(saved_state["time_scale_index"]))
		else:
			inventory.seed_starter_kit()
	inventory.changed.connect(_on_inventory_changed)
	player.global_position = spawn_result["position"]
	player.configure(voxel_world, inventory)
	hud.configure(voxel_world, player, player.interactor, inventory, world_clock)
	_register_world_entities(spawn_result["position"])
	_load_entity_state()
	if _world_id != DEMO_WORLD_ID:
		_configure_imported_resident_navigation()
	_session_ready = true
	if _entity_save_enabled and not _entity_state_found:
		_save_entity_state()
	if _gameplay_save_enabled and not bool(saved_state.get("found", false)):
		_save_gameplay_state()
	elif _gameplay_save_enabled and bool(saved_state.get("migrated", false)):
		_save_gameplay_state()
	_update_daylight()


func _register_world_entities(player_spawn_position: Vector3) -> void:
	var player_registration := entity_registry.register_entity("player:local", player, "player")
	if not bool(player_registration.get("ok", false)):
		hud.show_message(
			"Player entity registration failed: %s" % player_registration.get("error", ""), true
		)
		return
	var resident_spawn := voxel_world.get_safe_spawn_position(
		player_spawn_position + Vector3(4.0, 0.0, 0.0), 2
	)
	if not bool(resident_spawn.get("ok", false)):
		resident.queue_free()
		hud.show_message("The resident could not find safe ground and was not spawned.", true)
		return
	resident.global_position = resident_spawn["position"]
	var resident_registration := entity_registry.register_entity(
		resident.entity_id, resident, "npc", "city:demo"
	)
	if not bool(resident_registration.get("ok", false)):
		resident.queue_free()
		hud.show_message(
			"Resident registration failed: %s" % resident_registration.get("error", ""), true
		)
		return
	if _world_id == DEMO_WORLD_ID:
		var route_center: Vector3 = resident.global_position
		var navigation_region := DemoNavigationRouteScript.create_region(route_center)
		var patrol_points: Array[Vector3] = DemoNavigationRouteScript.create_patrol_points(
			route_center
		)
		if (
			navigation_region != null
			and not patrol_points.is_empty()
			and resident.set_patrol_points(patrol_points)
		):
			add_child(navigation_region)
		else:
			if navigation_region != null:
				navigation_region.free()
			hud.show_message(
				"The demo resident will use idle fallback; its route is invalid.", true
			)
	resident.configure_clock(world_clock)
	var vehicle_spawn := voxel_world.get_safe_spawn_position(
		player_spawn_position + Vector3(-7.0, 0.0, 0.0), 2
	)
	if not bool(vehicle_spawn.get("ok", false)):
		vehicle.queue_free()
		hud.show_message("The vehicle could not find safe ground and was not spawned.", true)
		return
	vehicle.global_position = vehicle_spawn["position"]
	var vehicle_registration := entity_registry.register_entity(
		vehicle.entity_id, vehicle, "vehicle", "city:demo"
	)
	if not bool(vehicle_registration.get("ok", false)):
		vehicle.queue_free()
		hud.show_message(
			"Vehicle registration failed: %s" % vehicle_registration.get("error", ""), true
		)


func _configure_imported_resident_navigation() -> void:
	if not is_instance_valid(resident) or resident.is_queued_for_deletion():
		return
	var region_coordinate := VoxelWorldData.region_for_world_position(
		voxel_world.world_index, resident.global_position
	)
	if not voxel_world.pin_region(region_coordinate):
		(
			hud
			. show_message(
				"The imported-world resident will use idle fallback; its home region could not be pinned.",
				true
			)
		)
		return
	_imported_navigation_coordinate = region_coordinate
	_imported_navigation_home_position = resident.global_position
	var home_region: VoxelRegion = voxel_world.loaded_regions.get(region_coordinate)
	var required_coordinates := VoxelNavigationRouteScript.required_region_coordinates(
		home_region, _imported_navigation_home_position
	)
	if required_coordinates.is_empty():
		voxel_world.unpin_region(region_coordinate)
		_imported_navigation_coordinate = Vector2i(2147483647, 2147483647)
		hud.show_message(
			"The imported-world resident will use idle fallback; its navigation area is invalid.",
			true
		)
		return
	_imported_navigation_pinned_regions.append(region_coordinate)
	var region_records: Dictionary = voxel_world.world_index.get("region_records", {})
	for required_coordinate in required_coordinates:
		if required_coordinate == region_coordinate or not region_records.has(required_coordinate):
			continue
		if not voxel_world.pin_region(required_coordinate):
			_release_imported_navigation_pins()
			_imported_navigation_coordinate = Vector2i(2147483647, 2147483647)
			hud.show_message(
				(
					"The imported-world resident will use idle fallback; a nearby route region "
					+ "could not be pinned."
				),
				true
			)
			return
		_imported_navigation_pinned_regions.append(required_coordinate)

	var setup_result := _rebuild_imported_resident_navigation()
	if not bool(setup_result.get("ok", false)):
		_release_imported_navigation_pins()
		_imported_navigation_coordinate = Vector2i(2147483647, 2147483647)
		_imported_navigation_bounds_by_region.clear()
		hud.show_message(
			(
				"The imported-world resident will use idle fallback: %s."
				% str(setup_result.get("error", "no walkable route was found"))
			),
			true
		)
		return
	resident.configure_clock(world_clock)


func _on_voxel_edit_committed(
	region_coordinate: Vector2i, local_cell: Vector3i, _previous_material: int, _material_id: int
) -> void:
	if _world_id == DEMO_WORLD_ID:
		return
	var bounds: Rect2i = _imported_navigation_bounds_by_region.get(region_coordinate, Rect2i())
	if not bounds.has_point(Vector2i(local_cell.x, local_cell.z)):
		return
	var had_active_route := (
		_imported_navigation_region != null
		and is_instance_valid(_imported_navigation_region)
		and not _imported_navigation_region.is_queued_for_deletion()
	)
	var refresh_result := _rebuild_imported_resident_navigation()
	if not bool(refresh_result.get("ok", false)) and had_active_route:
		(
			hud
			. show_message(
				(
					"The imported-world resident is idling because a voxel edit invalidated its route: %s."
					% str(refresh_result.get("error", "no safe route remains"))
				),
				true
			)
		)


func _rebuild_imported_resident_navigation() -> Dictionary:
	if not is_instance_valid(resident) or resident.is_queued_for_deletion():
		return {"ok": false, "error": "resident is unavailable"}
	var resident_region: VoxelRegion = voxel_world.loaded_regions.get(
		_imported_navigation_coordinate
	)
	if resident_region == null:
		var had_route := _discard_imported_navigation_region()
		resident.set_patrol_points([])
		resident.evaluate_activity(world_clock.hour_of_day(), false)
		return {
			"ok": false,
			"error": "the resident's voxel region is unavailable",
			"had_route": had_route
		}
	var navigation_regions: Dictionary = {}
	for coordinate in _imported_navigation_pinned_regions:
		var loaded_region: VoxelRegion = voxel_world.loaded_regions.get(coordinate)
		if loaded_region == null:
			continue
		navigation_regions[coordinate] = loaded_region
	var navigation_result := VoxelNavigationRouteScript.create_multiregion_patch(
		navigation_regions, _imported_navigation_coordinate, _imported_navigation_home_position
	)
	if not bool(navigation_result.get("ok", false)):
		var had_route := _discard_imported_navigation_region()
		resident.set_patrol_points([])
		resident.evaluate_activity(world_clock.hour_of_day(), false)
		return {
			"ok": false,
			"error": str(navigation_result.get("error", "no walkable route was found")),
			"had_route": had_route,
		}
	var navigation_region := navigation_result.get("navigation_region") as NavigationRegion3D
	var patrol_points: Variant = navigation_result.get("patrol_points", [])
	if navigation_region == null or not resident.set_patrol_points(patrol_points):
		if navigation_region != null:
			navigation_region.free()
		var had_route := _discard_imported_navigation_region()
		resident.set_patrol_points([])
		resident.evaluate_activity(world_clock.hour_of_day(), false)
		return {"ok": false, "error": "the rebuilt patrol route is invalid", "had_route": had_route}
	_discard_imported_navigation_region()
	resident_region.add_child(navigation_region)
	_imported_navigation_region = navigation_region
	_imported_navigation_bounds_by_region = navigation_result.get("cell_bounds_by_region", {})
	return {"ok": true, "region_count": int(navigation_result.get("region_count", 0))}


func _release_imported_navigation_pins() -> void:
	for coordinate in _imported_navigation_pinned_regions.duplicate():
		voxel_world.unpin_region(coordinate)
	_imported_navigation_pinned_regions.clear()


func _discard_imported_navigation_region() -> bool:
	if _imported_navigation_region == null or not is_instance_valid(_imported_navigation_region):
		_imported_navigation_region = null
		return false
	var previous_region := _imported_navigation_region
	var had_active_route := not previous_region.is_queued_for_deletion()
	var previous_parent := previous_region.get_parent()
	if previous_parent != null:
		previous_parent.remove_child(previous_region)
	previous_region.queue_free()
	_imported_navigation_region = null
	return had_active_route


func _process(delta: float) -> void:
	if not _session_ready:
		return
	_update_daylight()
	_auto_save_elapsed += delta
	if _auto_save_elapsed < AUTO_SAVE_INTERVAL_SECONDS:
		return
	_auto_save_elapsed = 0.0
	if _gameplay_save_enabled:
		_save_gameplay_state()
	if _entity_save_enabled:
		_save_entity_state()


func _unhandled_input(event: InputEvent) -> void:
	if not _session_ready:
		return
	if event.is_action_pressed("vehicle_interact"):
		_toggle_vehicle_driver()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("space_interact"):
		_toggle_interior_transition()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("pause") and vehicle.current_driver == player:
		var mouse_mode := Input.get_mouse_mode()
		Input.set_mouse_mode(
			(
				Input.MOUSE_MODE_VISIBLE
				if mouse_mode == Input.MOUSE_MODE_CAPTURED
				else Input.MOUSE_MODE_CAPTURED
			)
		)
		get_viewport().set_input_as_handled()
	elif (
		event is InputEventMouseButton
		and event.pressed
		and vehicle.current_driver == player
		and Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED
	):
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("time_faster"):
		world_clock.increase_time_scale()
		hud.show_message("World time: " + world_clock.formatted_time_scale(), false)
		_save_gameplay_state()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("time_slower"):
		world_clock.decrease_time_scale()
		hud.show_message("World time: " + world_clock.formatted_time_scale(), false)
		_save_gameplay_state()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("clock_pause"):
		var is_paused := world_clock.toggle_pause()
		hud.show_message("World clock %s." % ("paused" if is_paused else "resumed"), false)
		_save_gameplay_state()
		get_viewport().set_input_as_handled()


func _toggle_vehicle_driver() -> void:
	if not is_instance_valid(vehicle):
		hud.show_message("The demo vehicle is not available.", true)
		return
	var result := (
		vehicle.try_exit_driver()
		if vehicle.current_driver == player
		else vehicle.try_enter_driver(player)
	)
	if bool(result.get("ok", false)):
		hud.show_message(
			"Exited vehicle." if vehicle.current_driver == null else "Driving: WASD to steer.",
			false
		)
		_save_entity_state()
		return
	hud.show_message(str(result.get("error", "Vehicle interaction failed.")), true)


func _toggle_interior_transition() -> void:
	if vehicle.current_driver == player:
		hud.show_message("Exit the vehicle before changing spaces.", true)
		return
	var best_router: InteriorTransitionRouter
	var best_distance := INF
	var candidate_routers: Array[InteriorTransitionRouter] = [
		interior_router,
		backroom_router,
		kiosk_router,
	]
	for router: InteriorTransitionRouter in candidate_routers:
		var distance := router.interaction_distance(player)
		if distance < best_distance:
			best_router = router
			best_distance = distance
	if best_router == null or not best_router.is_within_interaction_range(player):
		hud.show_message("Move closer to an interior doorway to change spaces.", true)
		return
	var result := best_router.try_toggle_space(player)
	if not bool(result.get("ok", false)):
		hud.show_message(str(result.get("error", "Space transition failed.")), true)
		return
	var display_name := "the street"
	if player.current_space_id == WorldSpaceIdsScript.DEMO_COURTYARD:
		display_name = "the courtyard"
	elif player.current_space_id == WorldSpaceIdsScript.DEMO_BACKROOM:
		display_name = "the backroom (same world)"
	elif player.current_space_id == WorldSpaceIdsScript.DEMO_KIOSK:
		display_name = "the kiosk (same world)"
	hud.show_message("Entered %s." % display_name, false)
	_save_entity_state()


func _exit_tree() -> void:
	if not _session_ready:
		return
	if _gameplay_save_enabled:
		_save_gameplay_state()
	if _entity_save_enabled:
		_save_entity_state()


func _load_entity_state() -> void:
	var loaded_state := EntitySaveStoreScript.load_state(_entity_save_path, _world_id)
	if not bool(loaded_state.get("ok", false)):
		_entity_save_enabled = false
		hud.show_message(
			(
				"Entity save was preserved but not loaded: %s"
				% loaded_state.get("error", "invalid save")
			),
			true
		)
		return
	_entity_save_enabled = true
	_entity_state_found = bool(loaded_state.get("found", false))
	if not _entity_state_found:
		return
	var restore_result := entity_registry.restore_serialized_entities(loaded_state["entities"])
	if not bool(restore_result.get("ok", false)):
		_entity_save_enabled = false
		hud.show_message(
			(
				"Entity state was preserved but not applied: %s"
				% restore_result.get("error", "invalid entity state")
			),
			true
		)


func _save_entity_state() -> Dictionary:
	if not _entity_save_enabled or _entity_save_path.is_empty():
		return {"ok": false, "error": "entity saving is disabled"}
	var result := EntitySaveStoreScript.save_state(
		_entity_save_path, _world_id, entity_registry.serialized_entities()
	)
	if not bool(result.get("ok", false)):
		_entity_save_enabled = false
		hud.show_message(
			"NPC and vehicle state could not be saved: %s" % result.get("error", "unknown error"),
			true
		)
	return result


func _make_gameplay_save_path(world_id: String) -> String:
	var world_hash := world_id.sha256_text().substr(0, 24)
	return voxel_world.save_directory.path_join("gameplay_%s.json" % world_hash)


func _make_entity_save_path(world_id: String) -> String:
	var world_hash := world_id.sha256_text().substr(0, 24)
	return voxel_world.save_directory.path_join("entities_%s.json" % world_hash)


func _save_gameplay_state() -> void:
	if not _gameplay_save_enabled or inventory == null or _gameplay_save_path.is_empty():
		return
	var result := GameplaySaveStoreScript.save_state(
		_gameplay_save_path,
		_world_id,
		inventory.serialize(),
		world_clock.game_time_seconds,
		world_clock.scale_index
	)
	if not bool(result.get("ok", false)):
		_gameplay_save_enabled = false
		hud.show_message(
			(
				"Player progress could not be saved; further player-state saves are disabled: %s"
				% str(result.get("error", "unknown save error"))
			),
			true
		)


func _on_inventory_changed() -> void:
	if _session_ready:
		_save_gameplay_state()


func _update_daylight() -> void:
	var daylight := world_clock.daylight_factor()
	var hour := world_clock.hour_of_day()
	sun.rotation_degrees = Vector3(lerpf(8.0, -72.0, daylight), hour / 24.0 * 360.0 - 90.0, 0.0)
	sun.light_energy = lerpf(0.02, 1.15, daylight)
	sun.light_color = Color(0.38, 0.48, 0.75).lerp(Color(1.0, 0.88, 0.67), daylight)
	var environment := world_environment.environment
	if environment != null:
		environment.ambient_light_energy = lerpf(0.08, 0.42, daylight)
		environment.background_color = Color(0.018, 0.03, 0.08).lerp(
			Color(0.34, 0.48, 0.58), daylight
		)
