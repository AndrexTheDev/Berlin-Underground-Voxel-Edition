class_name ItemCatalog
extends RefCounted

## Stable item IDs and gameplay data; keep save files independent of display names.
const WORKBENCH_MATERIAL_ID := 8

const ITEMS := {
	"concrete_block":
	{
		"display_name": "Concrete block",
		"kind": "block",
		"material_id": 1,
		"max_stack": 64,
		"weight_kg": 3.0,
	},
	"asphalt_block":
	{
		"display_name": "Asphalt block",
		"kind": "block",
		"material_id": 2,
		"max_stack": 64,
		"weight_kg": 2.0,
	},
	"brick_block":
	{
		"display_name": "Brick block",
		"kind": "block",
		"material_id": 3,
		"max_stack": 64,
		"weight_kg": 2.2,
	},
	"wood_plank":
	{
		"display_name": "Wood block",
		"kind": "block",
		"material_id": 4,
		"max_stack": 64,
		"weight_kg": 1.0,
	},
	"glass_pane":
	{
		"display_name": "Glass block",
		"kind": "block",
		"material_id": 5,
		"max_stack": 64,
		"weight_kg": 1.4,
	},
	"soil":
	{
		"display_name": "Earth block",
		"kind": "block",
		"material_id": 6,
		"max_stack": 64,
		"weight_kg": 1.5,
	},
	"water_bucket":
	{
		"display_name": "Water block",
		"kind": "block",
		"material_id": 7,
		"max_stack": 16,
		"weight_kg": 8.0,
	},
	"workbench":
	{
		"display_name": "Workbench",
		"kind": "block",
		"material_id": WORKBENCH_MATERIAL_ID,
		"max_stack": 1,
		"weight_kg": 12.0,
	},
	"stone_piece":
	{
		"display_name": "Stone pieces",
		"kind": "resource",
		"material_id": 0,
		"max_stack": 64,
		"weight_kg": 0.8,
	},
	"asphalt_chunk":
	{
		"display_name": "Asphalt chunks",
		"kind": "resource",
		"material_id": 0,
		"max_stack": 64,
		"weight_kg": 1.0,
	},
	"clay_lump":
	{
		"display_name": "Clay lumps",
		"kind": "resource",
		"material_id": 0,
		"max_stack": 64,
		"weight_kg": 0.6,
	},
	"log":
	{
		"display_name": "Log",
		"kind": "resource",
		"material_id": 0,
		"max_stack": 32,
		"weight_kg": 4.0,
	},
	"sand":
	{
		"display_name": "Sand",
		"kind": "resource",
		"material_id": 0,
		"max_stack": 64,
		"weight_kg": 0.5,
	},
	"glass_shard":
	{
		"display_name": "Glass shards",
		"kind": "resource",
		"material_id": 0,
		"max_stack": 64,
		"weight_kg": 0.2,
	},
	"fuel":
	{
		"display_name": "Fuel",
		"kind": "resource",
		"material_id": 0,
		"max_stack": 32,
		"weight_kg": 1.0,
	},
	"stone_pickaxe":
	{
		"display_name": "Stone pickaxe",
		"kind": "tool",
		"material_id": 0,
		"tool_id": "pickaxe",
		"max_stack": 1,
		"weight_kg": 2.4,
	},
	"wood_hammer":
	{
		"display_name": "Wood hammer",
		"kind": "tool",
		"material_id": 0,
		"tool_id": "hammer",
		"max_stack": 1,
		"weight_kg": 1.5,
	},
	"garden_shovel":
	{
		"display_name": "Garden shovel",
		"kind": "tool",
		"material_id": 0,
		"tool_id": "shovel",
		"max_stack": 1,
		"weight_kg": 1.2,
	},
}

const PLACEABLE_ITEMS := {
	1: "concrete_block",
	2: "asphalt_block",
	3: "brick_block",
	4: "wood_plank",
	5: "glass_pane",
	6: "soil",
	7: "water_bucket",
	WORKBENCH_MATERIAL_ID: "workbench",
}

const HARVEST_DROPS := {
	1: "stone_piece",
	2: "asphalt_chunk",
	3: "clay_lump",
	4: "log",
	5: "glass_shard",
	6: "clay_lump",
	7: "water_bucket",
	WORKBENCH_MATERIAL_ID: "workbench",
}


static func item_ids() -> Array[String]:
	var result: Array[String] = []
	for item_id in ITEMS:
		result.append(str(item_id))
	result.sort()
	return result


static func has_item(item_id: String) -> bool:
	return ITEMS.has(item_id)


static func definition(item_id: String) -> Dictionary:
	if not ITEMS.has(item_id):
		return {}
	return ITEMS[item_id].duplicate(true)


static func display_name(item_id: String) -> String:
	return str(ITEMS.get(item_id, {}).get("display_name", "Unknown item"))


static func maximum_stack(item_id: String) -> int:
	return int(ITEMS.get(item_id, {}).get("max_stack", 0))


static func weight_kg(item_id: String) -> float:
	return float(ITEMS.get(item_id, {}).get("weight_kg", 0.0))


static func material_for_item(item_id: String) -> int:
	return int(ITEMS.get(item_id, {}).get("material_id", 0))


static func item_for_material(material_id: int) -> String:
	return str(PLACEABLE_ITEMS.get(material_id, ""))


static func harvest_drop_for_material(material_id: int) -> String:
	return str(HARVEST_DROPS.get(material_id, ""))


static func tool_id_for_item(item_id: String) -> String:
	return str(ITEMS.get(item_id, {}).get("tool_id", ""))
