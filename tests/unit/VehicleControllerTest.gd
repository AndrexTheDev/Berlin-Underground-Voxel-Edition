class_name VehicleControllerTest
extends GdUnitTestSuite

const VehicleScene = preload("res://scenes/vehicle.tscn")
const PlayerScene = preload("res://scenes/player.tscn")


func test_driver_handoff_restores_player_and_cameras_on_exit() -> void:
	var vehicle := VehicleScene.instantiate() as VehicleController
	var player := PlayerScene.instantiate() as PlayerController
	auto_free(vehicle)
	auto_free(player)
	add_child(vehicle)
	add_child(player)
	vehicle.global_position = Vector3(3.0, 0.0, 3.0)
	player.global_position = Vector3(3.5, 0.0, 3.0)
	var original_parent := player.get_parent()

	assert_bool(vehicle.get_node("CollisionShape3D").get("shape") != null).is_true()
	assert_int(vehicle.collision_layer).is_equal(8)
	var entered := vehicle.try_enter_driver(player)
	assert_bool(bool(entered.get("ok", false))).is_true()
	assert_bool(vehicle.current_driver == player).is_true()
	assert_bool(player.get_parent() == vehicle).is_true()
	assert_bool(player.visible).is_false()
	assert_bool(player.is_physics_processing()).is_false()
	assert_bool(vehicle.get_node("VehicleCamera").get("current")).is_true()

	var exited := vehicle.try_exit_driver()
	assert_bool(bool(exited.get("ok", false))).is_true()
	assert_bool(vehicle.current_driver == null).is_true()
	assert_bool(player.get_parent() == original_parent).is_true()
	assert_bool(player.visible).is_true()
	assert_bool(player.is_physics_processing()).is_true()
	assert_bool(player.camera.current).is_true()


func test_physics_rotation_updates_all_imported_wheel_meshes() -> void:
	var vehicle := VehicleScene.instantiate() as VehicleController
	auto_free(vehicle)
	add_child(vehicle)

	var wheels := vehicle.find_children("wheel-*", "MeshInstance3D", true, false)
	assert_int(wheels.size()).is_equal(4)
	var original_bases: Array[Basis] = []
	for wheel_value in wheels:
		var wheel := wheel_value as MeshInstance3D
		original_bases.append(wheel.transform.basis)

	vehicle._animate_wheels(2.0, 0.25)
	for index in range(wheels.size()):
		var wheel := wheels[index] as MeshInstance3D
		assert_bool(wheel.transform.basis.is_equal_approx(original_bases[index])).is_false()


func test_rejects_distant_driver_and_restores_serialized_state_safely() -> void:
	var vehicle := VehicleScene.instantiate() as VehicleController
	var player := PlayerScene.instantiate() as PlayerController
	auto_free(vehicle)
	auto_free(player)
	add_child(vehicle)
	add_child(player)
	vehicle.global_position = Vector3.ZERO
	player.global_position = Vector3(100.0, 0.0, 0.0)
	assert_bool(bool(vehicle.try_enter_driver(player).get("ok", true))).is_false()

	var saved_state := vehicle.serialize_state()
	saved_state["position_x"] = 12.0
	saved_state["position_y"] = 2.0
	saved_state["position_z"] = -7.0
	saved_state["rotation_y"] = 1.25
	saved_state["odometer_m"] = 54.0
	assert_bool(vehicle.restore_state(JSON.parse_string(JSON.stringify(saved_state)))).is_true()
	assert_bool(is_equal_approx(vehicle.global_position.x, 12.0)).is_true()
	assert_bool(is_equal_approx(vehicle.global_position.y, 2.0)).is_true()
	assert_bool(is_equal_approx(vehicle.global_position.z, -7.0)).is_true()
	assert_bool(is_equal_approx(vehicle.odometer_m, 54.0)).is_true()
	var unchanged_position := vehicle.global_position
	var invalid_state := saved_state.duplicate(true)
	invalid_state["position_x"] = INF
	assert_bool(vehicle.restore_state(invalid_state)).is_false()
	assert_bool(vehicle.global_position.is_equal_approx(unchanged_position)).is_true()
