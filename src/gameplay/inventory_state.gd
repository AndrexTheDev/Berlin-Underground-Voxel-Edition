class_name InventoryState
extends RefCounted

signal changed

const SLOT_COUNT := 24
const MAX_CARRY_WEIGHT_KG := 100.0
const STARTER_ITEMS := {
	"concrete_block": 4,
	"asphalt_block": 3,
	"brick_block": 3,
	"wood_plank": 2,
	"glass_pane": 2,
	"soil": 4,
	"water_bucket": 1,
	"workbench": 1,
	"stone_piece": 3,
	"asphalt_chunk": 2,
	"clay_lump": 2,
	"glass_shard": 2,
	"log": 1,
	"fuel": 2,
	"stone_pickaxe": 1,
	"wood_hammer": 1,
	"garden_shovel": 1,
}

var slots: Array[Dictionary] = []


func _init() -> void:
	_reset_empty_slots()


func count_item(item_id: String) -> int:
	var total := 0
	for slot in slots:
		if str(slot["item_id"]) == item_id:
			total += int(slot["amount"])
	return total


func total_weight_kg() -> float:
	var total := 0.0
	for slot in slots:
		var item_id := str(slot["item_id"])
		if not item_id.is_empty():
			total += ItemCatalog.weight_kg(item_id) * int(slot["amount"])
	return total


func can_remove_item(item_id: String, amount: int) -> bool:
	return amount > 0 and ItemCatalog.has_item(item_id) and count_item(item_id) >= amount


func can_add_item(item_id: String, amount: int) -> bool:
	if amount <= 0 or not ItemCatalog.has_item(item_id):
		return false
	var maximum_stack := ItemCatalog.maximum_stack(item_id)
	var free_stack_space := 0
	for slot in slots:
		if str(slot["item_id"]) == item_id:
			free_stack_space += maximum_stack - int(slot["amount"])
		elif str(slot["item_id"]).is_empty():
			free_stack_space += maximum_stack
	var item_weight := ItemCatalog.weight_kg(item_id)
	var remaining_weight := maxf(0.0, MAX_CARRY_WEIGHT_KG - total_weight_kg())
	var weight_capacity := (
		amount if item_weight <= 0.0 else int(floor(remaining_weight / item_weight))
	)
	return amount <= mini(free_stack_space, weight_capacity)


func add_item(item_id: String, amount: int) -> Dictionary:
	if amount <= 0 or not ItemCatalog.has_item(item_id):
		return _failure("item id or amount is invalid")
	var maximum_stack := ItemCatalog.maximum_stack(item_id)
	var free_stack_space := 0
	for slot in slots:
		if str(slot["item_id"]) == item_id:
			free_stack_space += maximum_stack - int(slot["amount"])
		elif str(slot["item_id"]).is_empty():
			free_stack_space += maximum_stack
	var item_weight := ItemCatalog.weight_kg(item_id)
	var remaining_weight := maxf(0.0, MAX_CARRY_WEIGHT_KG - total_weight_kg())
	var weight_capacity := (
		amount if item_weight <= 0.0 else int(floor(remaining_weight / item_weight))
	)
	var accepted := mini(amount, mini(free_stack_space, weight_capacity))
	if accepted <= 0:
		return {"ok": false, "added": 0, "remainder": amount, "error": "inventory is full"}
	var remaining := accepted
	for slot in slots:
		if str(slot["item_id"]) != item_id:
			continue
		var stack_space := maximum_stack - int(slot["amount"])
		var transferred := mini(stack_space, remaining)
		slot["amount"] = int(slot["amount"]) + transferred
		remaining -= transferred
		if remaining == 0:
			break
	if remaining > 0:
		for slot in slots:
			if not str(slot["item_id"]).is_empty():
				continue
			var transferred := mini(maximum_stack, remaining)
			slot["item_id"] = item_id
			slot["amount"] = transferred
			remaining -= transferred
			if remaining == 0:
				break
	changed.emit()
	return {"ok": accepted == amount, "added": accepted, "remainder": amount - accepted}


func remove_item(item_id: String, amount: int) -> Dictionary:
	if amount <= 0 or not ItemCatalog.has_item(item_id):
		return _failure("item id or amount is invalid")
	if count_item(item_id) < amount:
		return _failure("not enough %s" % ItemCatalog.display_name(item_id))
	var remaining := amount
	for slot in slots:
		if str(slot["item_id"]) != item_id:
			continue
		var transferred := mini(int(slot["amount"]), remaining)
		slot["amount"] = int(slot["amount"]) - transferred
		remaining -= transferred
		if int(slot["amount"]) == 0:
			slot["item_id"] = ""
		if remaining == 0:
			break
	changed.emit()
	return {"ok": true, "removed": amount}


func has_tool(tool_id: String) -> bool:
	if tool_id == "hand":
		return true
	for slot in slots:
		if (
			ItemCatalog.tool_id_for_item(str(slot["item_id"])) == tool_id
			and int(slot["amount"]) > 0
		):
			return true
	return false


func available_tool_ids() -> Array[String]:
	var result: Array[String] = ["hand"]
	for slot in slots:
		var tool_id := ItemCatalog.tool_id_for_item(str(slot["item_id"]))
		if not tool_id.is_empty() and int(slot["amount"]) > 0 and not result.has(tool_id):
			result.append(tool_id)
	return result


func serialize() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for slot in slots:
		result.append({"item_id": str(slot["item_id"]), "amount": int(slot["amount"])})
	return result


func load_serialized(serialized_slots: Variant) -> Dictionary:
	var validation := validate_serialized_slots(serialized_slots)
	if not bool(validation.get("ok", false)):
		return validation
	slots = validation["slots"]
	changed.emit()
	return {"ok": true, "weight_kg": total_weight_kg()}


func seed_starter_kit() -> Dictionary:
	_reset_empty_slots()
	for item_id in STARTER_ITEMS:
		var result := add_item(str(item_id), int(STARTER_ITEMS[item_id]))
		if not bool(result.get("ok", false)):
			return _failure("starter kit exceeds inventory capacity")
	changed.emit()
	return {"ok": true, "weight_kg": total_weight_kg()}


static func validate_serialized_slots(serialized_slots: Variant) -> Dictionary:
	if typeof(serialized_slots) != TYPE_ARRAY or serialized_slots.size() > SLOT_COUNT:
		return _failure("inventory save must be an array of at most %d slots" % SLOT_COUNT)
	var clean_slots: Array[Dictionary] = []
	var total_weight := 0.0
	for source_value in serialized_slots:
		if typeof(source_value) != TYPE_DICTIONARY:
			return _failure("inventory save contains a malformed slot")
		var source: Dictionary = source_value
		if typeof(source.get("item_id")) != TYPE_STRING or not _is_integer(source.get("amount")):
			return _failure("inventory slot is missing an item id or integer amount")
		var item_id := str(source["item_id"])
		var amount := int(source["amount"])
		if item_id.is_empty() and amount == 0:
			clean_slots.append({"item_id": "", "amount": 0})
			continue
		if item_id.is_empty() or amount <= 0 or not ItemCatalog.has_item(item_id):
			return _failure("inventory slot contains an unknown item or invalid stack")
		if amount > ItemCatalog.maximum_stack(item_id):
			return _failure("inventory slot exceeds the maximum stack size")
		total_weight += ItemCatalog.weight_kg(item_id) * amount
		clean_slots.append({"item_id": item_id, "amount": amount})
	while clean_slots.size() < SLOT_COUNT:
		clean_slots.append({"item_id": "", "amount": 0})
	if total_weight > MAX_CARRY_WEIGHT_KG:
		return _failure("inventory save exceeds the carry-weight limit")
	return {"ok": true, "slots": clean_slots, "weight_kg": total_weight}


func _reset_empty_slots() -> void:
	slots.clear()
	for _index in range(SLOT_COUNT):
		slots.append({"item_id": "", "amount": 0})


static func _is_integer(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) != TYPE_FLOAT:
		return false
	var number := float(value)
	return is_finite(number) and absf(number) <= 9007199254740991.0 and number == floor(number)


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
