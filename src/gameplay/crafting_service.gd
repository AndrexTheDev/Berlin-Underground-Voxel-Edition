class_name CraftingService
extends RefCounted


static func craft(inventory: InventoryState, recipe_id: String, at_workbench: bool) -> Dictionary:
	var recipe := RecipeBook.definition(recipe_id)
	if recipe.is_empty():
		return _failure("unknown recipe")
	if bool(recipe["requires_workbench"]) and not at_workbench:
		return _failure("this recipe requires a nearby workbench")
	var ingredients: Dictionary = recipe["ingredients"]
	for item_id in ingredients:
		if inventory.count_item(str(item_id)) < int(ingredients[item_id]):
			return _failure("missing %s" % ItemCatalog.display_name(str(item_id)))

	# Work against a validated copy so a full inventory never consumes inputs.
	var draft := InventoryState.new()
	var clone_result := draft.load_serialized(inventory.serialize())
	if not bool(clone_result.get("ok", false)):
		return _failure("inventory state could not be copied safely")
	for item_id in ingredients:
		var remove_result := draft.remove_item(str(item_id), int(ingredients[item_id]))
		if not bool(remove_result.get("ok", false)):
			return _failure("craft transaction could not consume its inputs")
	var output_item := str(recipe["output_item"])
	var output_amount := int(recipe["output_amount"])
	var output_result := draft.add_item(output_item, output_amount)
	if not bool(output_result.get("ok", false)):
		return _failure("not enough inventory capacity for the crafted output")
	var commit_result := inventory.load_serialized(draft.serialize())
	if not bool(commit_result.get("ok", false)):
		return _failure("craft transaction could not be committed")
	return {
		"ok": true,
		"recipe_id": recipe_id,
		"output_item": output_item,
		"output_amount": output_amount,
	}


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
