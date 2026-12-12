class_name VoxelEditStoreTest
extends GdUnitTestSuite

const EditStore = preload("res://src/world/voxel/voxel_edit_store.gd")
const TEST_SAVE_PATH := "user://tests/voxel_edit_store_test.json"


func test_persists_and_reloads_voxel_edits() -> void:
	_remove_test_save()
	var edits := [
		{"region_x": 4, "region_z": -3, "x": 7, "y": 42, "z": 11, "material_id": 0},
		{"region_x": 4, "region_z": -3, "x": 8, "y": 43, "z": 11, "material_id": 5},
	]
	var save_result := EditStore.save_edits(TEST_SAVE_PATH, "test-world", 32, edits)
	assert_bool(bool(save_result.get("ok", false))).is_true()
	var load_result := EditStore.load_edits(TEST_SAVE_PATH, "test-world", 32)
	assert_bool(bool(load_result.get("ok", false))).is_true()
	assert_array(load_result["edits"]).is_equal(edits)
	_remove_test_save()


func test_rejects_save_from_another_world_and_bad_coordinates() -> void:
	_remove_test_save()
	var edits := [{"region_x": 0, "region_z": 0, "x": 0, "y": 1, "z": 0, "material_id": 1}]
	var initial_save := EditStore.save_edits(TEST_SAVE_PATH, "world-a", 32, edits)
	assert_bool(bool(initial_save.get("ok", false))).is_true()
	var mismatch := EditStore.load_edits(TEST_SAVE_PATH, "world-b", 32)
	assert_bool(bool(mismatch.get("ok", true))).is_false()
	assert_str(str(mismatch.get("error", ""))).contains("different world")

	var invalid := [{"region_x": 0, "region_z": 0, "x": 32, "y": 1, "z": 0, "material_id": 1}]
	var invalid_result := EditStore.save_edits(TEST_SAVE_PATH, "world-a", 32, invalid)
	assert_bool(bool(invalid_result.get("ok", true))).is_false()
	assert_str(str(invalid_result.get("error", ""))).contains("coordinates")
	_remove_test_save()


func test_refuses_project_resource_paths() -> void:
	var result := EditStore.save_edits("res://should-not-write.json", "world", 32, [])
	assert_bool(bool(result.get("ok", true))).is_false()
	assert_str(str(result.get("error", ""))).contains("user://")


func _remove_test_save() -> void:
	for suffix in ["", ".tmp", ".bak"]:
		var path: String = TEST_SAVE_PATH + str(suffix)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
