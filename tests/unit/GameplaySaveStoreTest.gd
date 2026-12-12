class_name GameplaySaveStoreTest
extends GdUnitTestSuite

const SaveStore = preload("res://src/gameplay/gameplay_save_store.gd")
const Inventory = preload("res://src/gameplay/inventory_state.gd")
const SAVE_PATH := "user://tests/gameplay_save_store_test.json"
const WORLD_ID := "gameplay-save-test-world"


func test_round_trip_keeps_inventory_clock_and_world_identity() -> void:
	_remove_test_files()
	var inventory := Inventory.new()
	inventory.add_item("wood_plank", 3)
	inventory.add_item("stone_piece", 5)
	var save_result := SaveStore.save_state(SAVE_PATH, WORLD_ID, inventory.serialize(), 987.25, 4)
	assert_bool(bool(save_result.get("ok", false))).is_true()

	var loaded := SaveStore.load_state(SAVE_PATH, WORLD_ID)
	assert_bool(bool(loaded.get("ok", false))).is_true()
	assert_bool(bool(loaded.get("found", false))).is_true()
	assert_bool(bool(loaded.get("migrated", true))).is_false()
	assert_bool(is_equal_approx(float(loaded["game_time_seconds"]), 987.25)).is_true()
	assert_int(int(loaded["time_scale_index"])).is_equal(4)
	var restored_inventory := Inventory.new()
	(
		assert_bool(bool(restored_inventory.load_serialized(loaded["inventory"]).get("ok", false)))
		. is_true()
	)
	assert_int(restored_inventory.count_item("wood_plank")).is_equal(3)
	assert_int(restored_inventory.count_item("stone_piece")).is_equal(5)
	var wrong_world := SaveStore.load_state(SAVE_PATH, "another-world")
	assert_bool(bool(wrong_world.get("ok", true))).is_false()
	assert_str(str(wrong_world.get("error", ""))).contains("different world")
	_remove_test_files()


func test_v0_item_map_migrates_and_can_be_saved_as_current_schema() -> void:
	_remove_test_files()
	var make_directory_error := DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(SAVE_PATH.get_base_dir())
	)
	assert_bool(make_directory_error == OK or make_directory_error == ERR_ALREADY_EXISTS).is_true()
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	assert_bool(file != null).is_true()
	(
		file
		. store_string(
			(
				JSON
				. stringify(
					{
						"schema_version": 0,
						"world_id": WORLD_ID,
						"items": {"stone_piece": 4, "clay_lump": 2},
						"game_time_seconds": 1800.0,
						"time_scale_index": 1,
					}
				)
			)
		)
	)
	file.close()

	var migrated := SaveStore.load_state(SAVE_PATH, WORLD_ID)
	assert_bool(bool(migrated.get("ok", false))).is_true()
	assert_bool(bool(migrated.get("migrated", false))).is_true()
	assert_bool(is_equal_approx(float(migrated["game_time_seconds"]), 1800.0)).is_true()
	var migrated_inventory := Inventory.new()
	migrated_inventory.load_serialized(migrated["inventory"])
	assert_int(migrated_inventory.count_item("stone_piece")).is_equal(4)
	assert_int(migrated_inventory.count_item("clay_lump")).is_equal(2)

	var resaved := SaveStore.save_state(
		SAVE_PATH,
		WORLD_ID,
		migrated_inventory.serialize(),
		float(migrated["game_time_seconds"]),
		int(migrated["time_scale_index"])
	)
	assert_bool(bool(resaved.get("ok", false))).is_true()
	var current := SaveStore.load_state(SAVE_PATH, WORLD_ID)
	assert_bool(bool(current.get("migrated", true))).is_false()
	_remove_test_files()


func test_rejects_corrupt_or_out_of_range_gameplay_saves() -> void:
	_remove_test_files()
	var make_directory_error := DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(SAVE_PATH.get_base_dir())
	)
	assert_bool(make_directory_error == OK or make_directory_error == ERR_ALREADY_EXISTS).is_true()
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	file.store_string("not-json")
	file.close()
	var corrupt := SaveStore.load_state(SAVE_PATH, WORLD_ID)
	assert_bool(bool(corrupt.get("ok", true))).is_false()
	assert_str(str(corrupt.get("error", ""))).contains("invalid JSON")
	var original := FileAccess.open(SAVE_PATH, FileAccess.READ)
	assert_str(original.get_as_text()).is_equal("not-json")
	original.close()

	var inventory := Inventory.new()
	var foreign := SaveStore.save_state(
		"res://unsafe.json", WORLD_ID, inventory.serialize(), 0.0, 2
	)
	assert_bool(bool(foreign.get("ok", true))).is_false()
	var invalid_clock := SaveStore.save_state(SAVE_PATH, WORLD_ID, inventory.serialize(), -1.0, 2)
	assert_bool(bool(invalid_clock.get("ok", true))).is_false()
	_remove_test_files()


func _remove_test_files() -> void:
	for suffix in ["", ".tmp", ".bak"]:
		var path: String = SAVE_PATH + str(suffix)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
