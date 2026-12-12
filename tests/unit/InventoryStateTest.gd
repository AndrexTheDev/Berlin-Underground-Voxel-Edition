class_name InventoryStateTest
extends GdUnitTestSuite

const Inventory = preload("res://src/gameplay/inventory_state.gd")


func test_add_remove_and_weight_limit_preserve_item_counts() -> void:
	var inventory := Inventory.new()
	var added := inventory.add_item("concrete_block", 100)
	assert_bool(bool(added.get("ok", true))).is_false()
	assert_int(int(added["added"])).is_equal(33)
	assert_int(int(added["remainder"])).is_equal(67)
	assert_int(inventory.count_item("concrete_block")).is_equal(33)
	assert_bool(is_equal_approx(inventory.total_weight_kg(), 99.0)).is_true()

	var resource_added := inventory.add_item("stone_piece", 1)
	assert_bool(bool(resource_added.get("ok", false))).is_true()
	assert_bool(inventory.remove_item("concrete_block", 2).get("ok", false)).is_true()
	assert_int(inventory.count_item("concrete_block")).is_equal(31)
	assert_bool(inventory.remove_item("concrete_block", 100).get("ok", true)).is_false()
	assert_int(inventory.count_item("concrete_block")).is_equal(31)


func test_starter_kit_fits_and_has_data_driven_tools() -> void:
	var inventory := Inventory.new()
	var result := inventory.seed_starter_kit()
	assert_bool(bool(result.get("ok", false))).is_true()
	assert_bool(inventory.total_weight_kg() <= Inventory.MAX_CARRY_WEIGHT_KG).is_true()
	assert_bool(inventory.has_tool("pickaxe")).is_true()
	assert_bool(inventory.has_tool("hammer")).is_true()
	assert_bool(inventory.has_tool("shovel")).is_true()
	assert_bool(inventory.available_tool_ids().has("hand")).is_true()
	assert_int(inventory.count_item("workbench")).is_equal(1)
	assert_int(inventory.count_item("water_bucket")).is_equal(1)
	assert_bool(inventory.can_remove_item("workbench", 1)).is_true()


func test_serialized_inventory_validation_is_atomic_and_bounded() -> void:
	var inventory := Inventory.new()
	inventory.add_item("brick_block", 7)
	var inventory_before := inventory.serialize()
	var malformed := [{"item_id": "missing_item", "amount": 2}]
	var failed := inventory.load_serialized(malformed)
	assert_bool(bool(failed.get("ok", true))).is_false()
	assert_array(inventory.serialize()).is_equal(inventory_before)

	var valid := [{"item_id": "wood_plank", "amount": 3}]
	var loaded := inventory.load_serialized(valid)
	assert_bool(bool(loaded.get("ok", false))).is_true()
	assert_int(inventory.count_item("wood_plank")).is_equal(3)
	assert_int(inventory.slots.size()).is_equal(Inventory.SLOT_COUNT)
