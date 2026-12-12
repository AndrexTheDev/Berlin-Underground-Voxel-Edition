class_name InteriorTransitionRouterTest
extends GdUnitTestSuite

const RouterScene = preload("res://scenes/interior_transition_router.tscn")
const BackroomRouterScene = preload("res://scenes/backroom_transition_router.tscn")
const KioskRouterScene = preload("res://scenes/kiosk_transition_router.tscn")
const PlayerScene = preload("res://scenes/player.tscn")
const VehicleScene = preload("res://scenes/vehicle.tscn")
const SpaceIds = preload("res://src/entities/world_space_ids.gd")


func test_transition_is_proximity_bounded_and_toggles_stable_space_identity() -> void:
	var router := RouterScene.instantiate() as InteriorTransitionRouter
	var player := PlayerScene.instantiate() as PlayerController
	auto_free(router)
	auto_free(player)
	add_child(router)
	add_child(player)
	router.enabled = true
	var exterior_marker := router.get_node("FirstInteraction") as Marker3D
	var interior_arrival := router.get_node("SecondArrival") as Marker3D
	player.global_position = exterior_marker.global_position + Vector3(5.0, 0.0, 0.0)
	var too_far := router.try_toggle_space(player)
	assert_bool(bool(too_far.get("ok", true))).is_false()
	assert_str(player.current_space_id).is_equal(SpaceIds.EXTERIOR)

	player.global_position = exterior_marker.global_position
	player.velocity = Vector3(3.0, 0.0, 1.0)
	var entered := router.try_toggle_space(player)
	assert_bool(bool(entered.get("ok", false))).is_true()
	assert_str(player.current_space_id).is_equal(SpaceIds.DEMO_COURTYARD)
	assert_bool(player.global_position.is_equal_approx(interior_arrival.global_position)).is_true()
	assert_bool(player.velocity.is_zero_approx()).is_true()

	var exited := router.try_toggle_space(player)
	assert_bool(bool(exited.get("ok", false))).is_true()
	assert_str(player.current_space_id).is_equal(SpaceIds.EXTERIOR)


func test_courtyard_and_backroom_form_a_reversible_transition_chain() -> void:
	var courtyard_router := RouterScene.instantiate() as InteriorTransitionRouter
	var backroom_router := BackroomRouterScene.instantiate() as InteriorTransitionRouter
	var player := PlayerScene.instantiate() as PlayerController
	auto_free(courtyard_router)
	auto_free(backroom_router)
	auto_free(player)
	add_child(courtyard_router)
	add_child(backroom_router)
	add_child(player)
	courtyard_router.enabled = true
	backroom_router.enabled = true
	player.global_position = (
		(courtyard_router.get_node("FirstInteraction") as Marker3D).global_position
	)

	assert_bool(SpaceIds.is_supported(SpaceIds.DEMO_BACKROOM)).is_true()
	assert_bool(bool(courtyard_router.try_toggle_space(player).get("ok", false))).is_true()
	assert_str(player.current_space_id).is_equal(SpaceIds.DEMO_COURTYARD)
	var courtyard_arrival := player.global_position
	(
		assert_bool(
			(
				courtyard_router.interaction_distance(player)
				< backroom_router.interaction_distance(player)
			)
		)
		. is_true()
	)

	player.global_position = (
		(backroom_router.get_node("FirstInteraction") as Marker3D).global_position
	)
	assert_bool(bool(backroom_router.try_toggle_space(player).get("ok", false))).is_true()
	assert_str(player.current_space_id).is_equal(SpaceIds.DEMO_BACKROOM)
	assert_bool(bool(backroom_router.try_toggle_space(player).get("ok", false))).is_true()
	assert_str(player.current_space_id).is_equal(SpaceIds.DEMO_COURTYARD)
	assert_bool(player.global_position.is_equal_approx(courtyard_arrival)).is_true()
	(
		assert_bool(
			(
				courtyard_router.interaction_distance(player)
				< backroom_router.interaction_distance(player)
			)
		)
		. is_true()
	)
	assert_bool(bool(courtyard_router.try_toggle_space(player).get("ok", false))).is_true()
	assert_str(player.current_space_id).is_equal(SpaceIds.EXTERIOR)


func test_standalone_kiosk_transition_is_reversible_and_save_safe() -> void:
	var router := KioskRouterScene.instantiate() as InteriorTransitionRouter
	var player := PlayerScene.instantiate() as PlayerController
	auto_free(router)
	auto_free(player)
	add_child(router)
	add_child(player)
	router.enabled = true
	var exterior_interaction := router.get_node("FirstInteraction") as Marker3D
	var kiosk_arrival := router.get_node("SecondArrival") as Marker3D
	player.global_transform = exterior_interaction.global_transform

	var entered := router.try_toggle_space(player)
	assert_bool(bool(entered.get("ok", false))).is_true()
	assert_str(player.current_space_id).is_equal(SpaceIds.DEMO_KIOSK)
	assert_bool(player.global_position.is_equal_approx(kiosk_arrival.global_position)).is_true()

	var saved_state: Variant = JSON.parse_string(JSON.stringify(player.serialize_state()))
	player.current_space_id = SpaceIds.EXTERIOR
	player.global_position = Vector3.ZERO
	assert_bool(player.restore_state(saved_state)).is_true()
	assert_str(player.current_space_id).is_equal(SpaceIds.DEMO_KIOSK)
	assert_bool(player.global_position.is_equal_approx(kiosk_arrival.global_position)).is_true()

	var exited := router.try_toggle_space(player)
	assert_bool(bool(exited.get("ok", false))).is_true()
	assert_str(player.current_space_id).is_equal(SpaceIds.EXTERIOR)


func test_player_space_and_transform_round_trip_is_validated() -> void:
	var player := PlayerScene.instantiate() as PlayerController
	auto_free(player)
	add_child(player)
	player.global_position = Vector3(8.5, 3.0, 6.5)
	player.rotation.y = 0.75
	player.camera.rotation.x = deg_to_rad(-20.0)
	player.current_space_id = SpaceIds.DEMO_COURTYARD
	var saved_state: Variant = JSON.parse_string(JSON.stringify(player.serialize_state()))
	player.global_position = Vector3.ZERO
	player.current_space_id = SpaceIds.EXTERIOR
	assert_bool(player.restore_state(saved_state)).is_true()
	assert_bool(player.global_position.is_equal_approx(Vector3(8.5, 3.0, 6.5))).is_true()
	assert_bool(is_equal_approx(player.rotation.y, 0.75)).is_true()
	assert_bool(is_equal_approx(player.camera.rotation.x, deg_to_rad(-20.0))).is_true()
	assert_str(player.current_space_id).is_equal(SpaceIds.DEMO_COURTYARD)

	var invalid_state: Dictionary = (saved_state as Dictionary).duplicate(true)
	invalid_state["space_id"] = "interior:unknown"
	assert_bool(player.restore_state(invalid_state)).is_false()
	assert_str(player.current_space_id).is_equal(SpaceIds.DEMO_COURTYARD)

	var legacy_state: Dictionary = saved_state.duplicate(true)
	legacy_state.erase("camera_pitch")
	legacy_state.erase("space_id")
	assert_bool(player.restore_state(legacy_state)).is_true()
	assert_str(player.current_space_id).is_equal(SpaceIds.EXTERIOR)


func test_vehicle_driver_is_not_persisted_as_a_detached_player() -> void:
	var registry := EntityRegistry.new()
	var vehicle := VehicleScene.instantiate() as VehicleController
	var player := PlayerScene.instantiate() as PlayerController
	auto_free(registry)
	auto_free(vehicle)
	auto_free(player)
	add_child(registry)
	add_child(vehicle)
	add_child(player)
	(
		assert_bool(
			bool(registry.register_entity("player:local", player, "player").get("ok", false))
		)
		. is_true()
	)
	(
		assert_bool(
			bool(registry.register_entity("vehicle:demo:car", vehicle, "vehicle").get("ok", false))
		)
		. is_true()
	)
	assert_int(registry.serialized_entities().size()).is_equal(2)
	assert_bool(bool(vehicle.try_enter_driver(player).get("ok", false))).is_true()
	assert_int(registry.serialized_entities().size()).is_equal(1)
	assert_bool(bool(vehicle.try_exit_driver().get("ok", false))).is_true()
	assert_int(registry.serialized_entities().size()).is_equal(2)
