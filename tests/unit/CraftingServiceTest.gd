class_name CraftingServiceTest
extends GdUnitTestSuite

const Inventory = preload("res://src/gameplay/inventory_state.gd")
const Crafting = preload("res://src/gameplay/crafting_service.gd")
const RecipeData = preload("res://src/gameplay/recipe_book.gd")


func test_crafting_requires_a_workbench_and_conserves_resources() -> void:
	var inventory := Inventory.new()
	inventory.add_item("stone_piece", 2)
	inventory.add_item("clay_lump", 1)
	var inventory_before := inventory.serialize()

	var denied := Crafting.craft(inventory, "concrete_batch", false)
	assert_bool(bool(denied.get("ok", true))).is_false()
	assert_str(str(denied.get("error", ""))).contains("workbench")
	assert_array(inventory.serialize()).is_equal(inventory_before)

	var crafted := Crafting.craft(inventory, "concrete_batch", true)
	assert_bool(bool(crafted.get("ok", false))).is_true()
	assert_int(inventory.count_item("stone_piece")).is_equal(0)
	assert_int(inventory.count_item("clay_lump")).is_equal(0)
	assert_int(inventory.count_item("concrete_block")).is_equal(2)


func test_missing_inputs_or_full_output_capacity_consume_nothing() -> void:
	var missing_inventory := Inventory.new()
	var missing := Crafting.craft(missing_inventory, "brick_batch", true)
	assert_bool(bool(missing.get("ok", true))).is_false()
	assert_int(missing_inventory.count_item("clay_lump")).is_equal(0)

	var heavy_inventory := Inventory.new()
	heavy_inventory.add_item("concrete_block", 32)
	heavy_inventory.add_item("stone_piece", 2)
	heavy_inventory.add_item("clay_lump", 1)
	var inventory_before := heavy_inventory.serialize()
	var no_capacity := Crafting.craft(heavy_inventory, "concrete_batch", true)
	assert_bool(bool(no_capacity.get("ok", true))).is_false()
	assert_str(str(no_capacity.get("error", ""))).contains("capacity")
	assert_array(heavy_inventory.serialize()).is_equal(inventory_before)


func test_recipe_data_is_stable_and_unknown_recipes_are_rejected() -> void:
	var recipe_ids := RecipeData.recipe_ids()
	assert_bool(recipe_ids.has("concrete_batch")).is_true()
	assert_bool(recipe_ids.has("glass_batch")).is_true()
	var inventory := Inventory.new()
	var unknown := Crafting.craft(inventory, "free_blocks", true)
	assert_bool(bool(unknown.get("ok", true))).is_false()
