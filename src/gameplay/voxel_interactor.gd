class_name VoxelInteractor
extends Node

signal selection_changed(material_id: int, material_name: String)
signal tool_changed(tool_id: String, tool_name: String)
signal interaction_result(message: String, succeeded: bool)
signal crafting_menu_changed(is_open: bool)

const MATERIAL_NAMES := {
	1: "Concrete",
	2: "Asphalt",
	3: "Brick",
	4: "Wood",
	5: "Glass",
	6: "Soil",
	7: "Water",
	ItemCatalog.WORKBENCH_MATERIAL_ID: "Workbench",
}
const WORKBENCH_USE_RADIUS_M := 3.0
const MAX_TRACKED_VOXEL_DAMAGE := 4096
const PLACE_COOLDOWN_SECONDS := 0.2
const FAILED_RAY_COOLDOWN_SECONDS := 0.25

var voxel_world: VoxelWorld
var player: CharacterBody3D
var camera: Camera3D
var inventory: InventoryState
var selected_material := 1
var selected_tool_id := "hand"

var _damage_by_voxel: Dictionary = {}
var _tool_cooldown_remaining := 0.0
var _place_cooldown_remaining := 0.0
var _crafting_menu_open := false


func configure(
	world: VoxelWorld,
	player_node: CharacterBody3D,
	player_camera: Camera3D,
	inventory_state: InventoryState = null
) -> void:
	voxel_world = world
	player = player_node
	camera = player_camera
	inventory = inventory_state if inventory_state != null else InventoryState.new()
	_emit_selection()
	_emit_tool_selection()


func _process(delta: float) -> void:
	if voxel_world == null or player == null or camera == null:
		return
	_tool_cooldown_remaining = maxf(0.0, _tool_cooldown_remaining - delta)
	_place_cooldown_remaining = maxf(0.0, _place_cooldown_remaining - delta)
	_handle_selection_input()
	if Input.is_action_just_pressed("cycle_tool"):
		_cycle_tool()
	if Input.is_action_just_pressed("open_crafting"):
		_toggle_crafting_menu()
	if Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
		return
	if Input.is_action_pressed("voxel_break"):
		_mine_target()
	elif Input.is_action_just_pressed("voxel_place"):
		_place_target()


func select_material(material_id: int) -> void:
	_select_material(material_id)


func close_crafting_menu() -> void:
	if not _crafting_menu_open:
		return
	_crafting_menu_open = false
	crafting_menu_changed.emit(false)


func select_inventory_item(item_id: String) -> void:
	var definition := ItemCatalog.definition(item_id)
	if definition.is_empty():
		interaction_result.emit("Unknown inventory item.", false)
		return
	var kind := str(definition.get("kind", ""))
	if kind == "block":
		_select_material(int(definition.get("material_id", 0)))
	elif kind == "tool":
		_select_tool(ItemCatalog.tool_id_for_item(item_id))
	else:
		interaction_result.emit(
			"%s is a resource, not an active tool or block." % ItemCatalog.display_name(item_id),
			false
		)


func craft_recipe(recipe_id: String) -> Dictionary:
	var at_workbench := _is_near_workbench()
	var result := CraftingService.craft(inventory, recipe_id, at_workbench)
	if not bool(result.get("ok", false)):
		interaction_result.emit(str(result.get("error", "Crafting failed.")), false)
		return result
	var output_item := str(result["output_item"])
	var output_amount := int(result["output_amount"])
	interaction_result.emit(
		"Crafted %s ×%d." % [ItemCatalog.display_name(output_item), output_amount], true
	)
	return result


func _handle_selection_input() -> void:
	if Input.is_action_just_pressed("select_concrete"):
		_select_material(1)
	elif Input.is_action_just_pressed("select_asphalt"):
		_select_material(2)
	elif Input.is_action_just_pressed("select_brick"):
		_select_material(3)
	elif Input.is_action_just_pressed("select_wood"):
		_select_material(4)
	elif Input.is_action_just_pressed("select_glass"):
		_select_material(5)
	elif Input.is_action_just_pressed("select_soil"):
		_select_material(6)
	elif Input.is_action_just_pressed("select_water"):
		_select_material(7)
	elif Input.is_action_just_pressed("select_workbench"):
		_select_material(ItemCatalog.WORKBENCH_MATERIAL_ID)


func _select_material(material_id: int) -> void:
	if not MATERIAL_NAMES.has(material_id):
		return
	selected_material = material_id
	_emit_selection()


func _emit_selection() -> void:
	selection_changed.emit(selected_material, str(MATERIAL_NAMES.get(selected_material, "Unknown")))


func _cycle_tool() -> void:
	var tools := inventory.available_tool_ids()
	if tools.is_empty():
		return
	var current_index := tools.find(selected_tool_id)
	var next_index := (current_index + 1) % tools.size()
	_select_tool(tools[next_index])


func _select_tool(tool_id: String) -> void:
	if not inventory.has_tool(tool_id):
		interaction_result.emit("You do not have that tool.", false)
		return
	selected_tool_id = tool_id
	_emit_tool_selection()


func _emit_tool_selection() -> void:
	tool_changed.emit(selected_tool_id, _tool_display_name(selected_tool_id))


func _tool_display_name(tool_id: String) -> String:
	match tool_id:
		"pickaxe":
			return "Stone pickaxe"
		"hammer":
			return "Wood hammer"
		"shovel":
			return "Garden shovel"
		_:
			return "Hands"


func _toggle_crafting_menu() -> void:
	if _crafting_menu_open:
		close_crafting_menu()
		return
	if not _is_near_workbench():
		interaction_result.emit("Place a workbench nearby to craft recipes.", false)
		return
	_crafting_menu_open = true
	crafting_menu_changed.emit(true)


func _is_near_workbench() -> bool:
	if voxel_world == null or player == null:
		return false
	return voxel_world.has_material_nearby(
		player.global_position + Vector3.UP * 0.9,
		ItemCatalog.WORKBENCH_MATERIAL_ID,
		WORKBENCH_USE_RADIUS_M
	)


# gdlint: disable=max-returns
func _mine_target() -> void:
	if _tool_cooldown_remaining > 0.0:
		return
	var tool_profile := VoxelDamageModel.profile(selected_tool_id)
	var hit := _raycast(float(tool_profile["reach_m"]))
	if hit.is_empty():
		_tool_cooldown_remaining = FAILED_RAY_COOLDOWN_SECONDS
		interaction_result.emit("Nothing is in reach.", false)
		return
	if not hit.get("collider") is VoxelRegion:
		_tool_cooldown_remaining = FAILED_RAY_COOLDOWN_SECONDS
		interaction_result.emit("This object cannot be mined.", false)
		return
	var voxel_size := float(voxel_world.world_index["voxel_size_m"])
	var target_position: Vector3 = hit["position"] - hit["normal"] * voxel_size * 0.01
	var material_id := voxel_world.get_voxel_at_world(target_position)
	if material_id <= 0:
		_tool_cooldown_remaining = FAILED_RAY_COOLDOWN_SECONDS
		interaction_result.emit("The target voxel is already empty.", false)
		return
	var voxel_key := _voxel_key(target_position, voxel_size)
	var previous_damage: Dictionary = _damage_by_voxel.get(voxel_key, {})
	var accumulated_damage := 0.0
	if int(previous_damage.get("material_id", material_id)) == material_id:
		accumulated_damage = float(previous_damage.get("damage", 0.0))
	var hit_result := VoxelDamageModel.apply_hit(material_id, accumulated_damage, selected_tool_id)
	if not bool(hit_result.get("ok", false)):
		_tool_cooldown_remaining = FAILED_RAY_COOLDOWN_SECONDS
		interaction_result.emit(str(hit_result.get("error", "Tool hit was rejected.")), false)
		return
	_tool_cooldown_remaining = float(tool_profile["cooldown_s"])
	if not bool(hit_result["broken"]):
		_store_damage(voxel_key, material_id, float(hit_result["total_damage"]))
		var damaged_percent := (
			100.0
			* (1.0 - float(hit_result["remaining_health"]) / float(hit_result["maximum_health"]))
		)
		interaction_result.emit(
			"Mining %s · %.0f%%" % [_material_name(material_id), damaged_percent], true
		)
		return

	var drop_item := ItemCatalog.harvest_drop_for_material(material_id)
	if drop_item.is_empty():
		interaction_result.emit("This voxel has no configured resource drop.", false)
		return
	if not inventory.can_add_item(drop_item, 1):
		_store_damage(voxel_key, material_id, float(hit_result["total_damage"]))
		interaction_result.emit("Inventory full; clear space before collecting this drop.", false)
		return
	var edit_result := voxel_world.try_edit_voxel(target_position, 0)
	if not bool(edit_result.get("ok", false)):
		interaction_result.emit(
			str(edit_result.get("error", "The voxel could not be removed.")), false
		)
		return
	var add_result := inventory.add_item(drop_item, 1)
	if not bool(add_result.get("ok", false)):
		var accepted := int(add_result.get("added", 0))
		if accepted > 0:
			inventory.remove_item(drop_item, accepted)
		voxel_world.try_edit_voxel(target_position, material_id)
		interaction_result.emit("The resource could not be added; the voxel was restored.", false)
		return
	_damage_by_voxel.erase(voxel_key)
	interaction_result.emit(
		(
			"Mined %s · collected %s."
			% [_material_name(material_id), ItemCatalog.display_name(drop_item)]
		),
		true
	)


func _place_target() -> void:
	if _place_cooldown_remaining > 0.0:
		return
	var item_id := ItemCatalog.item_for_material(selected_material)
	if item_id.is_empty():
		interaction_result.emit("That material cannot be placed.", false)
		return
	if not inventory.can_remove_item(item_id, 1):
		interaction_result.emit(
			"No %s available to place." % ItemCatalog.display_name(item_id), false
		)
		return
	var tool_profile := VoxelDamageModel.profile(selected_tool_id)
	var hit := _raycast(float(tool_profile["reach_m"]))
	if hit.is_empty():
		interaction_result.emit("Nothing is in reach.", false)
		return
	if not hit.get("collider") is VoxelRegion:
		interaction_result.emit("This surface cannot be built on.", false)
		return
	var voxel_size := float(voxel_world.world_index["voxel_size_m"])
	var target_position: Vector3 = hit["position"] + hit["normal"] * voxel_size * 0.01
	var target_center := Vector3(
		(floor(target_position.x / voxel_size) + 0.5) * voxel_size,
		(floor(target_position.y / voxel_size) + 0.5) * voxel_size,
		(floor(target_position.z / voxel_size) + 0.5) * voxel_size
	)
	if target_center.distance_to(player.global_position + Vector3.UP * 0.9) < 0.8:
		interaction_result.emit("Move away before placing a voxel.", false)
		return
	var remove_result := inventory.remove_item(item_id, 1)
	if not bool(remove_result.get("ok", false)):
		interaction_result.emit(
			str(remove_result.get("error", "The item could not be consumed.")), false
		)
		return
	var edit_result := voxel_world.try_edit_voxel(target_position, selected_material)
	if not bool(edit_result.get("ok", false)):
		inventory.add_item(item_id, 1)
		interaction_result.emit(
			str(edit_result.get("error", "The voxel could not be placed.")), false
		)
		return
	_place_cooldown_remaining = PLACE_COOLDOWN_SECONDS
	_damage_by_voxel.erase(_voxel_key(target_position, voxel_size))
	interaction_result.emit("Placed %s · saved locally." % _material_name(selected_material), true)


func _store_damage(voxel_key: String, material_id: int, damage: float) -> void:
	if not _damage_by_voxel.has(voxel_key) and _damage_by_voxel.size() >= MAX_TRACKED_VOXEL_DAMAGE:
		var oldest_keys: Array = _damage_by_voxel.keys()
		if not oldest_keys.is_empty():
			_damage_by_voxel.erase(oldest_keys[0])
	_damage_by_voxel[voxel_key] = {"material_id": material_id, "damage": damage}


func _raycast(reach_m: float) -> Dictionary:
	var origin := camera.global_position
	var direction := -camera.global_transform.basis.z
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * reach_m)
	query.collision_mask = 1
	query.exclude = [player.get_rid()]
	return camera.get_world_3d().direct_space_state.intersect_ray(query)


func _voxel_key(world_position: Vector3, voxel_size: float) -> String:
	return (
		"%d,%d,%d"
		% [
			int(floor(world_position.x / voxel_size)),
			int(floor(world_position.y / voxel_size)),
			int(floor(world_position.z / voxel_size)),
		]
	)


func _material_name(material_id: int) -> String:
	return str(MATERIAL_NAMES.get(material_id, "Unknown material"))
