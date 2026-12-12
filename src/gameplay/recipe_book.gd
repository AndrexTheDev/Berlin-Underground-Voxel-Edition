class_name RecipeBook
extends RefCounted

## Recipe definitions are data; recipes cannot bypass inventory conservation rules.
const RECIPES := {
	"concrete_batch":
	{
		"display_name": "Concrete blocks ×2",
		"output_item": "concrete_block",
		"output_amount": 2,
		"ingredients": {"stone_piece": 2, "clay_lump": 1},
		"requires_workbench": true,
	},
	"asphalt_batch":
	{
		"display_name": "Asphalt blocks ×2",
		"output_item": "asphalt_block",
		"output_amount": 2,
		"ingredients": {"asphalt_chunk": 2, "fuel": 1},
		"requires_workbench": true,
	},
	"brick_batch":
	{
		"display_name": "Brick blocks ×2",
		"output_item": "brick_block",
		"output_amount": 2,
		"ingredients": {"clay_lump": 2, "fuel": 1},
		"requires_workbench": true,
	},
	"wood_batch":
	{
		"display_name": "Wood blocks ×4",
		"output_item": "wood_plank",
		"output_amount": 4,
		"ingredients": {"log": 1},
		"requires_workbench": true,
	},
	"glass_batch":
	{
		"display_name": "Glass blocks ×2",
		"output_item": "glass_pane",
		"output_amount": 2,
		"ingredients": {"glass_shard": 2, "fuel": 1},
		"requires_workbench": true,
	},
}


static func recipe_ids() -> Array[String]:
	var result: Array[String] = []
	for recipe_id in RECIPES:
		result.append(str(recipe_id))
	result.sort()
	return result


static func definition(recipe_id: String) -> Dictionary:
	if not RECIPES.has(recipe_id):
		return {}
	return RECIPES[recipe_id].duplicate(true)
