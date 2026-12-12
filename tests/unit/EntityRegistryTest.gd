class_name EntityRegistryTest
extends GdUnitTestSuite

const VehicleScene = preload("res://scenes/vehicle.tscn")


func test_serializable_entities_can_be_restored_by_stable_identity() -> void:
	var registry := EntityRegistry.new()
	auto_free(registry)
	add_child(registry)
	var vehicle := VehicleScene.instantiate() as VehicleController
	auto_free(vehicle)
	add_child(vehicle)
	vehicle.global_position = Vector3(12.0, 2.0, -7.0)
	(
		assert_bool(
			bool(registry.register_entity("vehicle:demo:car", vehicle, "vehicle").get("ok", false))
		)
		. is_true()
	)
	var saved_entities := registry.serialized_entities()
	assert_int(saved_entities.size()).is_equal(1)
	vehicle.global_position = Vector3.ZERO
	var restored := registry.restore_serialized_entities(saved_entities)
	assert_bool(bool(restored.get("ok", false))).is_true()
	assert_bool(is_equal_approx(vehicle.global_position.x, 12.0)).is_true()
	assert_bool(is_equal_approx(vehicle.global_position.y, 2.0)).is_true()
	assert_bool(is_equal_approx(vehicle.global_position.z, -7.0)).is_true()


func test_registers_owned_entities_and_tracks_tree_lifecycle() -> void:
	var registry := EntityRegistry.new()
	auto_free(registry)
	add_child(registry)
	var resident := Node3D.new()
	registry.add_child(resident)

	var registered := registry.register_entity("npc:resident-01", resident, "npc", "city:demo")
	assert_bool(bool(registered.get("ok", false))).is_true()
	assert_int(registry.registered_count()).is_equal(1)
	assert_bool(registry.resolve_entity("npc:resident-01") == resident).is_true()
	assert_str(str(resident.get_meta(EntityRegistry.ENTITY_ID_META))).is_equal("npc:resident-01")
	assert_int(registry.entities_owned_by("city:demo").size()).is_equal(1)

	var alternate_parent := Node3D.new()
	add_child(alternate_parent)
	registry.remove_child(resident)
	alternate_parent.add_child(resident)
	await get_tree().process_frame
	assert_int(registry.registered_count()).is_equal(1)
	assert_bool(registry.resolve_entity("npc:resident-01") == resident).is_true()

	var duplicate_entity := Node3D.new()
	registry.add_child(duplicate_entity)
	var duplicate_result := registry.register_entity("npc:resident-01", duplicate_entity, "npc")
	assert_bool(bool(duplicate_result.get("ok", true))).is_false()
	var invalid_entity := Node3D.new()
	registry.add_child(invalid_entity)
	var invalid := registry.register_entity("../outside", invalid_entity, "npc")
	assert_bool(bool(invalid.get("ok", true))).is_false()

	resident.queue_free()
	await get_tree().process_frame
	assert_int(registry.registered_count()).is_equal(0)
	assert_bool(registry.resolve_entity("npc:resident-01") == null).is_true()


func test_registry_capacity_is_bounded() -> void:
	var registry := EntityRegistry.new()
	auto_free(registry)
	add_child(registry)
	for index in range(EntityRegistry.MAX_ENTITIES):
		var entity := Node3D.new()
		registry.add_child(entity)
		var result := registry.register_entity("npc:%d" % index, entity, "npc")
		assert_bool(bool(result.get("ok", false))).is_true()
	var overflow_entity := Node3D.new()
	registry.add_child(overflow_entity)
	var overflow := registry.register_entity("npc:overflow", overflow_entity, "npc")
	assert_bool(bool(overflow.get("ok", true))).is_false()
	assert_int(registry.registered_count()).is_equal(EntityRegistry.MAX_ENTITIES)
