class_name PlacementAuditTest
extends GdUnitTestSuite

const PlayerScene = preload("res://scenes/player.tscn")
const NpcScene = preload("res://scenes/npc.tscn")
const VehicleScene = preload("res://scenes/vehicle.tscn")


func test_player_and_npc_collision_and_mesh_origins_are_ground_level() -> void:
	var player := PlayerScene.instantiate() as PlayerController
	var resident := NpcScene.instantiate() as NpcAgent
	auto_free(player)
	auto_free(resident)
	add_child(player)
	add_child(resident)

	var player_collision := player.get_node("CollisionShape3D") as CollisionShape3D
	var player_capsule := player_collision.shape as CapsuleShape3D
	assert_bool(player.scale.is_equal_approx(Vector3.ONE)).is_true()
	assert_int(player.collision_layer).is_equal(2)
	assert_int(player.collision_mask).is_equal(13)
	assert_bool(player_collision.scale.is_equal_approx(Vector3.ONE)).is_true()
	(
		assert_bool(is_equal_approx(player_collision.position.y - player_capsule.height * 0.5, 0.0))
		. is_true()
	)

	var npc_collision := resident.get_node("CollisionShape3D") as CollisionShape3D
	var npc_capsule := npc_collision.shape as CapsuleShape3D
	var npc_mesh := resident.get_node("MeshInstance3D") as MeshInstance3D
	var npc_capsule_mesh := npc_mesh.mesh as CapsuleMesh
	assert_bool(resident.scale.is_equal_approx(Vector3.ONE)).is_true()
	assert_int(resident.collision_layer).is_equal(4)
	assert_int(resident.collision_mask).is_equal(3)
	assert_bool(npc_collision.scale.is_equal_approx(Vector3.ONE)).is_true()
	assert_bool(npc_mesh.scale.is_equal_approx(Vector3.ONE)).is_true()
	assert_bool(is_equal_approx(npc_collision.position.y - npc_capsule.height * 0.5, 0.0)).is_true()
	assert_bool(is_equal_approx(npc_mesh.position.y - npc_capsule_mesh.height * 0.5, 0.0)).is_true()


func test_vehicle_uses_ground_aligned_wheels_with_unit_physics_scale() -> void:
	var vehicle := VehicleScene.instantiate() as VehicleController
	auto_free(vehicle)
	add_child(vehicle)

	var chassis_collision := vehicle.get_node("CollisionShape3D") as CollisionShape3D
	var chassis_shape := chassis_collision.shape as BoxShape3D
	assert_bool(vehicle.scale.is_equal_approx(Vector3.ONE)).is_true()
	assert_int(vehicle.collision_layer).is_equal(8)
	assert_int(vehicle.collision_mask).is_equal(3)
	assert_bool(chassis_collision.scale.is_equal_approx(Vector3.ONE)).is_true()
	assert_bool(chassis_collision.position.y - chassis_shape.size.y * 0.5 > 0.0).is_true()

	var model_root := vehicle.get_node("KenneyTruck") as Node3D
	assert_bool(model_root.scale.is_equal_approx(Vector3.ONE)).is_true()
	var wheel_meshes := vehicle.find_children("wheel-*", "MeshInstance3D", true, false)
	var wheel_collisions := vehicle.find_children(
		"WheelCollision*", "CollisionShape3D", true, false
	)
	assert_int(wheel_meshes.size()).is_equal(4)
	assert_int(wheel_collisions.size()).is_equal(4)
	var wheel_collision_names := {
		"wheel-front-left": "WheelCollisionFrontLeft",
		"wheel-front-right": "WheelCollisionFrontRight",
		"wheel-back-left": "WheelCollisionRearLeft",
		"wheel-back-right": "WheelCollisionRearRight",
	}
	for wheel_value in wheel_meshes:
		var wheel := wheel_value as MeshInstance3D
		assert_bool(wheel.mesh != null).is_true()
		assert_bool(wheel.scale.is_equal_approx(Vector3.ONE)).is_true()
		assert_bool(is_equal_approx(wheel.global_position.y - 0.3, 0.0)).is_true()
		var collision_name: String = wheel_collision_names[str(wheel.name)]
		var wheel_collision := vehicle.get_node(collision_name) as CollisionShape3D
		(
			assert_bool(wheel_collision.global_position.is_equal_approx(wheel.global_position))
			. is_true()
		)
	for collision_value in wheel_collisions:
		var wheel_collision := collision_value as CollisionShape3D
		var shape := wheel_collision.shape as CylinderShape3D
		assert_bool(wheel_collision.scale.is_equal_approx(Vector3.ONE)).is_true()
		assert_bool(is_equal_approx(wheel_collision.position.y - shape.radius, 0.0)).is_true()
