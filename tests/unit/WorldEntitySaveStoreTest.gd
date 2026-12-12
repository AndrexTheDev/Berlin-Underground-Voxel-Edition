class_name WorldEntitySaveStoreTest
extends GdUnitTestSuite

const SaveStore = preload("res://src/gameplay/world_entity_save_store.gd")
const VehicleScene = preload("res://scenes/vehicle.tscn")
const SAVE_PATH := "user://tests/world_entity_save_store_test.json"
const WORLD_ID := "entity-save-test-world"


func test_round_trip_restores_vehicle_state_from_json_numbers() -> void:
	_remove_test_files()
	var entities := [
		{
			"entity_id": "vehicle:demo:car",
			"kind": "vehicle",
			"state":
			{
				"position_x": 12.5,
				"position_y": 3.0,
				"position_z": -4.25,
				"rotation_y": 0.75,
				"odometer_m": 123.5,
			},
		}
	]
	var saved := SaveStore.save_state(SAVE_PATH, WORLD_ID, entities)
	assert_bool(bool(saved.get("ok", false))).is_true()
	assert_int(int(saved.get("entity_count", 0))).is_equal(1)
	var loaded := SaveStore.load_state(SAVE_PATH, WORLD_ID)
	assert_bool(bool(loaded.get("ok", false))).is_true()
	assert_bool(bool(loaded.get("found", false))).is_true()
	var vehicle := VehicleScene.instantiate() as VehicleController
	auto_free(vehicle)
	add_child(vehicle)
	assert_bool(vehicle.restore_state(loaded["entities"][0]["state"])).is_true()
	assert_bool(is_equal_approx(vehicle.global_position.x, 12.5)).is_true()
	assert_bool(is_equal_approx(vehicle.global_position.y, 3.0)).is_true()
	assert_bool(is_equal_approx(vehicle.global_position.z, -4.25)).is_true()
	assert_bool(is_equal_approx(vehicle.odometer_m, 123.5)).is_true()
	var wrong_world := SaveStore.load_state(SAVE_PATH, "another-world")
	assert_bool(bool(wrong_world.get("ok", true))).is_false()
	_remove_test_files()


func test_rejects_duplicate_ids_oversize_states_and_unsafe_paths() -> void:
	_remove_test_files()
	var state := {"position_x": 0.0}
	var duplicate_entities := [
		{"entity_id": "npc:one", "kind": "npc", "state": state},
		{"entity_id": "npc:one", "kind": "npc", "state": state},
	]
	(
		assert_bool(
			bool(SaveStore.save_state(SAVE_PATH, WORLD_ID, duplicate_entities).get("ok", true))
		)
		. is_false()
	)
	var oversized_state := {"payload": "x".repeat(SaveStore.MAX_ENTITY_STATE_BYTES + 1)}
	var oversized_entities := [
		{"entity_id": "npc:one", "kind": "npc", "state": oversized_state},
	]
	(
		assert_bool(
			bool(SaveStore.save_state(SAVE_PATH, WORLD_ID, oversized_entities).get("ok", true))
		)
		. is_false()
	)
	(
		assert_bool(bool(SaveStore.save_state("res://unsafe.json", WORLD_ID, []).get("ok", true)))
		. is_false()
	)
	_remove_test_files()


func _remove_test_files() -> void:
	for suffix in ["", ".tmp", ".bak"]:
		var path: String = SAVE_PATH + str(suffix)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
