class_name VoxelWorld
extends Node3D

signal world_status(message: String, is_error: bool)
signal voxel_edit_committed(
	region_coordinate: Vector2i, local_cell: Vector3i, previous_material: int, material_id: int
)

## Region streaming, save migration boundary, and authoritative local voxel edit API.
const VOID_RECOVERY_HEIGHT_M := -64.0
const WORLD_BOUNDARY_HEIGHT_M := 2048.0
const WORLD_BOUNDARY_CENTER_Y := 0.0
const WORLD_BOUNDARY_THICKNESS_M := 0.5
const PLAYER_HEIGHT_M := 1.8
const MAX_NEARBY_PROBE_CELLS := 300000
const MAX_PINNED_REGIONS := 12

@export_file("*.json") var index_path := "res://assets/demo_world/region_index.json"
@export_range(0, 8, 1) var stream_radius := 1
@export var save_directory := "user://saves"

var world_index: Dictionary = {}
var loaded_regions: Dictionary = {}
var world_ready := false
var save_writable := true
var player: CharacterBody3D
var _last_stream_center := Vector2i(2147483647, 2147483647)
var _edit_records: Dictionary = {}
var _edits_by_region: Dictionary = {}
var _pinned_regions: Dictionary = {}
var _save_path := ""
var _save_warning := ""
var _boundary_bodies: Array[StaticBody3D] = []


func _ready() -> void:
	add_to_group("voxel_world")


func load_world() -> Dictionary:
	var loaded_index := VoxelWorldData.load_index(index_path)
	if not bool(loaded_index.get("ok", false)):
		return loaded_index
	world_index = loaded_index
	_build_world_boundaries()
	var world_id := str(world_index["world_id"])
	var world_hash := world_id.sha256_text().substr(0, 24)
	_save_path = save_directory.path_join("world_%s.json" % world_hash)
	var stored_edits := VoxelEditStore.load_edits(
		_save_path, world_id, int(world_index["region_size_voxels"])
	)
	if bool(stored_edits.get("ok", false)):
		for edit_value in stored_edits["edits"]:
			var edit: Dictionary = edit_value
			var coordinate := Vector2i(int(edit["region_x"]), int(edit["region_z"]))
			if not world_index["region_records"].has(coordinate):
				stored_edits = {
					"ok": false, "error": "save contains an edit for a region outside this world"
				}
				break
			_register_edit(edit)
	if not bool(stored_edits.get("ok", false)):
		save_writable = false
		_save_warning = (
			"World edits were not loaded: %s. " % str(stored_edits.get("error", "invalid save"))
			+ "The save file was preserved; editing is disabled for this session."
		)
		_edit_records.clear()
		_edits_by_region.clear()

	var spawn_region := _nearest_region_to_origin()
	if spawn_region == Vector2i(2147483647, 2147483647):
		return _failure("world index has no usable regions")
	var first_region := _load_region(spawn_region)
	if not bool(first_region.get("ok", false)):
		return first_region
	_update_streaming(spawn_region)
	world_ready = true
	if not _save_warning.is_empty():
		world_status.emit(_save_warning, true)
	else:
		world_status.emit("World loaded. Changes save locally on this device.", false)
	return {"ok": true, "spawn_region": spawn_region, "warning": _save_warning}


func set_player(player_node: CharacterBody3D) -> void:
	player = player_node
	if world_ready:
		_update_streaming(
			VoxelWorldData.region_for_world_position(world_index, player.global_position)
		)


func pin_region(coordinate: Vector2i) -> bool:
	if not world_ready or not world_index.get("region_records", {}).has(coordinate):
		return false
	if not _pinned_regions.has(coordinate) and _pinned_regions.size() >= MAX_PINNED_REGIONS:
		return false
	_pinned_regions[coordinate] = true
	if not loaded_regions.has(coordinate):
		var load_result := _load_region(coordinate)
		if not bool(load_result.get("ok", false)):
			_pinned_regions.erase(coordinate)
			return false
	var center := _nearest_region_to_origin()
	if is_instance_valid(player):
		center = VoxelWorldData.region_for_world_position(world_index, player.global_position)
	_update_streaming(center)
	return loaded_regions.has(coordinate)


func unpin_region(coordinate: Vector2i) -> bool:
	if not _pinned_regions.has(coordinate):
		return false
	_pinned_regions.erase(coordinate)
	var center := _nearest_region_to_origin()
	if is_instance_valid(player):
		center = VoxelWorldData.region_for_world_position(world_index, player.global_position)
	_update_streaming(center)
	return true


func get_spawn_position() -> Dictionary:
	if not world_ready:
		return _failure("world is not loaded")
	var coordinate := _nearest_region_to_origin()
	var region: VoxelRegion = loaded_regions.get(coordinate)
	if region == null:
		return _failure("starting region could not be streamed")
	var bounds: Dictionary = world_index["bounds"]
	var origin_region: Vector2i = world_index["origin_region"]
	var region_world_size := float(world_index["region_world_size_m"])
	var center_easting := (float(bounds["min_easting"]) + float(bounds["max_easting"])) * 0.5
	var center_northing := (float(bounds["min_northing"]) + float(bounds["max_northing"])) * 0.5
	var world_center_x := center_easting - float(origin_region.x) * region_world_size
	var world_center_z := center_northing - float(origin_region.y) * region_world_size
	var preferred_x := int(
		floor((world_center_x - region.position.x) / float(world_index["voxel_size_m"]))
	)
	var preferred_z := int(
		floor((world_center_z - region.position.z) / float(world_index["voxel_size_m"]))
	)
	var clearance_voxels := int(ceil(PLAYER_HEIGHT_M / float(world_index["voxel_size_m"])))
	return _find_safe_spawn_in_region(region, preferred_x, preferred_z, clearance_voxels)


func get_safe_spawn_position(
	preferred_world_position: Vector3, clearance_voxels: int = 2
) -> Dictionary:
	if not world_ready:
		return _failure("world is not loaded")
	if (
		not is_finite(preferred_world_position.x)
		or not is_finite(preferred_world_position.y)
		or not is_finite(preferred_world_position.z)
		or clearance_voxels < 1
		or clearance_voxels > 16
	):
		return _failure("safe-spawn request is outside the allowed range")
	var coordinate := VoxelWorldData.region_for_world_position(
		world_index, preferred_world_position
	)
	var region: VoxelRegion = loaded_regions.get(coordinate)
	if region == null:
		return _failure("preferred region is not currently streamed")
	var local_position := region.to_local(preferred_world_position)
	var voxel_size := float(world_index["voxel_size_m"])
	var preferred_x := int(floor(local_position.x / voxel_size))
	var preferred_z := int(floor(local_position.z / voxel_size))
	return _find_safe_spawn_in_region(region, preferred_x, preferred_z, clearance_voxels)


func _find_safe_spawn_in_region(
	region: VoxelRegion, preferred_x: int, preferred_z: int, clearance_voxels: int
) -> Dictionary:
	var local_spawn := region.find_spawn_position(preferred_x, preferred_z, clearance_voxels)
	if not bool(local_spawn.get("ok", false)):
		return local_spawn
	return {"ok": true, "position": region.to_global(local_spawn["local_position"])}


func get_voxel_at_world(world_position: Vector3) -> int:
	if world_index.is_empty():
		return 0
	var coordinate := VoxelWorldData.region_for_world_position(world_index, world_position)
	var region: VoxelRegion = loaded_regions.get(coordinate)
	if region == null:
		return 0
	var local_position := region.to_local(world_position)
	var voxel_size := float(world_index["voxel_size_m"])
	var local_x := int(floor(local_position.x / voxel_size))
	var local_z := int(floor(local_position.z / voxel_size))
	var absolute_y := int(floor(world_position.y / voxel_size))
	return region.get_voxel_local(local_x, absolute_y, local_z)


func has_material_nearby(world_position: Vector3, material_id: int, radius_m: float) -> bool:
	if (
		not world_ready
		or material_id <= 0
		or material_id > VoxelRegionData.MAX_MATERIAL_ID
		or not is_finite(radius_m)
		or radius_m < 0.0
		or radius_m > 12.0
	):
		return false
	var voxel_size := float(world_index["voxel_size_m"])
	var radius_voxels := int(ceil(radius_m / voxel_size))
	var probe_width := radius_voxels * 2 + 1
	if probe_width * probe_width * probe_width > MAX_NEARBY_PROBE_CELLS:
		return false
	var center_x := int(floor(world_position.x / voxel_size))
	var center_y := int(floor(world_position.y / voxel_size))
	var center_z := int(floor(world_position.z / voxel_size))
	var radius_squared := radius_m * radius_m
	for y in range(center_y - radius_voxels, center_y + radius_voxels + 1):
		for z in range(center_z - radius_voxels, center_z + radius_voxels + 1):
			for x in range(center_x - radius_voxels, center_x + radius_voxels + 1):
				var cell_center := Vector3(
					(x + 0.5) * voxel_size, (y + 0.5) * voxel_size, (z + 0.5) * voxel_size
				)
				if cell_center.distance_squared_to(world_position) > radius_squared:
					continue
				if get_voxel_at_global_grid(x, y, z) == material_id:
					return true
	return false


func get_voxel_at_global_grid(global_x: int, absolute_y: int, global_z: int) -> int:
	if not world_ready and world_index.is_empty():
		return 0
	var region_size := int(world_index["region_size_voxels"])
	var region_offset_x := int(floor(float(global_x) / float(region_size)))
	var region_offset_z := int(floor(float(global_z) / float(region_size)))
	var origin_region: Vector2i = world_index["origin_region"]
	var coordinate := origin_region + Vector2i(region_offset_x, region_offset_z)
	var region: VoxelRegion = loaded_regions.get(coordinate)
	if region == null:
		return 0
	var local_x := global_x - region_offset_x * region_size
	var local_z := global_z - region_offset_z * region_size
	return region.get_voxel_local(local_x, absolute_y, local_z)


# gdlint: disable=max-returns
func try_edit_voxel(world_position: Vector3, material_id: int) -> Dictionary:
	if not world_ready:
		return _failure("world is not ready")
	if not save_writable:
		return _failure("world editing is disabled because the existing save needs recovery")
	if material_id < 0 or material_id > VoxelRegionData.MAX_MATERIAL_ID:
		return _failure("unknown material selection")
	var coordinate := VoxelWorldData.region_for_world_position(world_index, world_position)
	var region: VoxelRegion = loaded_regions.get(coordinate)
	if region == null:
		return _failure("target region is not loaded")
	var local_position := region.to_local(world_position)
	var local_x := int(floor(local_position.x / float(world_index["voxel_size_m"])))
	var local_z := int(floor(local_position.z / float(world_index["voxel_size_m"])))
	var absolute_y := int(floor(world_position.y / float(world_index["voxel_size_m"])))
	if (
		local_x < 0
		or local_x >= region.region_width
		or local_z < 0
		or local_z >= region.region_depth
	):
		return _failure("target is outside the loaded region")
	var previous_material := region.get_voxel_local(local_x, absolute_y, local_z)
	if material_id == 0 and previous_material == 0:
		return _failure("there is no voxel at the target")
	if material_id != 0 and previous_material != 0:
		return _failure("the target voxel is occupied")
	if not region.set_voxel_local(local_x, absolute_y, local_z, material_id):
		return _failure("voxel edit was rejected by the region safety limits")
	var edit := {
		"region_x": coordinate.x,
		"region_z": coordinate.y,
		"x": local_x,
		"y": absolute_y,
		"z": local_z,
		"material_id": material_id,
	}
	var edit_key := _edit_key(edit)
	var had_previous_edit := _edit_records.has(edit_key)
	var previous_edit: Dictionary = _edit_records.get(edit_key, {})
	_register_edit(edit)
	var save_result := _save_edits()
	if not bool(save_result.get("ok", false)):
		region.set_voxel_local(local_x, absolute_y, local_z, previous_material)
		if had_previous_edit:
			_edit_records[edit_key] = previous_edit
		else:
			_edit_records.erase(edit_key)
		_rebuild_region_edit_list(coordinate)
		_rebuild_neighbors(coordinate, local_x, local_z)
		save_writable = false
		var message := (
			"Edit was rolled back because it could not be saved: %s"
			% str(save_result.get("error", "unknown save error"))
		)
		world_status.emit(message, true)
		return _failure(message)
	_rebuild_neighbors(coordinate, local_x, local_z)
	voxel_edit_committed.emit(
		coordinate, Vector3i(local_x, absolute_y, local_z), previous_material, material_id
	)
	return {"ok": true, "material_id": material_id, "previous_material": previous_material}


func _process(_delta: float) -> void:
	if not world_ready or player == null or not is_instance_valid(player):
		return
	if player.global_position.y < VOID_RECOVERY_HEIGHT_M:
		var spawn_result := get_spawn_position()
		if bool(spawn_result.get("ok", false)):
			player.global_position = spawn_result["position"]
			player.velocity = Vector3.ZERO
			world_status.emit("Recovered you to the nearest safe starting point.", true)
	var center := VoxelWorldData.region_for_world_position(world_index, player.global_position)
	if center != _last_stream_center:
		_update_streaming(center)


func _update_streaming(center: Vector2i) -> void:
	var required: Dictionary = {}
	var region_records: Dictionary = world_index["region_records"]
	for coordinate_value in region_records.keys():
		var coordinate: Vector2i = coordinate_value
		if (
			absi(coordinate.x - center.x) <= stream_radius
			and absi(coordinate.y - center.y) <= stream_radius
		):
			required[coordinate] = true
	for coordinate_value in _pinned_regions.keys():
		var coordinate: Vector2i = coordinate_value
		if region_records.has(coordinate):
			required[coordinate] = true
	for coordinate_value in required.keys():
		var coordinate: Vector2i = coordinate_value
		if not loaded_regions.has(coordinate):
			var result := _load_region(coordinate)
			if not bool(result.get("ok", false)):
				world_status.emit(
					(
						"Could not stream region %d,%d: %s"
						% [coordinate.x, coordinate.y, result.get("error", "unknown error")]
					),
					true
				)
	for coordinate_value in loaded_regions.keys().duplicate():
		var coordinate: Vector2i = coordinate_value
		if not required.has(coordinate):
			var region: VoxelRegion = loaded_regions[coordinate]
			loaded_regions.erase(coordinate)
			region.queue_free()
	_last_stream_center = center
	for region_value in loaded_regions.values():
		(region_value as VoxelRegion).rebuild_mesh()


func _build_world_boundaries() -> void:
	for body in _boundary_bodies:
		if is_instance_valid(body):
			body.queue_free()
	_boundary_bodies.clear()
	var records: Dictionary = world_index["region_records"]
	var coordinates: Array = records.keys()
	if coordinates.is_empty():
		return
	var origin_region: Vector2i = world_index["origin_region"]
	var region_span_m := float(world_index["region_world_size_m"])
	var first_coordinate: Vector2i = coordinates[0]
	var minimum_x := first_coordinate.x
	var maximum_x := first_coordinate.x
	var minimum_z := first_coordinate.y
	var maximum_z := first_coordinate.y
	for coordinate_value in coordinates:
		var coordinate: Vector2i = coordinate_value
		minimum_x = mini(minimum_x, coordinate.x)
		maximum_x = maxi(maximum_x, coordinate.x)
		minimum_z = mini(minimum_z, coordinate.y)
		maximum_z = maxi(maximum_z, coordinate.y)
	var west_x := float(minimum_x - origin_region.x) * region_span_m
	var east_x := float(maximum_x - origin_region.x + 1) * region_span_m
	var north_z := float(minimum_z - origin_region.y) * region_span_m
	var south_z := float(maximum_z - origin_region.y + 1) * region_span_m
	var world_width := east_x - west_x
	var world_depth := south_z - north_z
	_add_boundary(
		"Boundary_West",
		Vector3(west_x, WORLD_BOUNDARY_CENTER_Y, north_z + world_depth * 0.5),
		Vector3(WORLD_BOUNDARY_THICKNESS_M, WORLD_BOUNDARY_HEIGHT_M, world_depth)
	)
	_add_boundary(
		"Boundary_East",
		Vector3(east_x, WORLD_BOUNDARY_CENTER_Y, north_z + world_depth * 0.5),
		Vector3(WORLD_BOUNDARY_THICKNESS_M, WORLD_BOUNDARY_HEIGHT_M, world_depth)
	)
	_add_boundary(
		"Boundary_North",
		Vector3(west_x + world_width * 0.5, WORLD_BOUNDARY_CENTER_Y, north_z),
		Vector3(world_width, WORLD_BOUNDARY_HEIGHT_M, WORLD_BOUNDARY_THICKNESS_M)
	)
	_add_boundary(
		"Boundary_South",
		Vector3(west_x + world_width * 0.5, WORLD_BOUNDARY_CENTER_Y, south_z),
		Vector3(world_width, WORLD_BOUNDARY_HEIGHT_M, WORLD_BOUNDARY_THICKNESS_M)
	)


func _add_boundary(body_name: String, position_value: Vector3, size_value: Vector3) -> void:
	var body := StaticBody3D.new()
	body.name = body_name
	body.position = position_value
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := BoxShape3D.new()
	shape.size = size_value
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	add_child(body)
	_boundary_bodies.append(body)


func _load_region(coordinate: Vector2i) -> Dictionary:
	if loaded_regions.has(coordinate):
		return {"ok": true}
	var decoded := VoxelWorldData.load_region(world_index, coordinate)
	if not bool(decoded.get("ok", false)):
		return decoded
	var region := VoxelRegion.new()
	var origin_region: Vector2i = world_index["origin_region"]
	var region_size := int(world_index["region_size_voxels"])
	var grid_origin := Vector2i(
		(coordinate.x - origin_region.x) * region_size,
		(coordinate.y - origin_region.y) * region_size
	)
	region.name = "Region_%d_%d" % [coordinate.x, coordinate.y]
	region.configure(decoded, self, coordinate, grid_origin, float(world_index["voxel_size_m"]))
	region.position = decoded["world_position"]
	loaded_regions[coordinate] = region
	add_child(region)
	_apply_saved_edits(region)
	region.rebuild_mesh()
	return {"ok": true, "region": region}


func _nearest_region_to_origin() -> Vector2i:
	if world_index.is_empty():
		return Vector2i(2147483647, 2147483647)
	var origin_region: Vector2i = world_index["origin_region"]
	var best_coordinate := Vector2i(2147483647, 2147483647)
	var best_distance := 2147483647
	var records: Dictionary = world_index["region_records"]
	for coordinate_value in records.keys():
		var coordinate: Vector2i = coordinate_value
		var distance := absi(coordinate.x - origin_region.x) + absi(coordinate.y - origin_region.y)
		if distance < best_distance:
			best_coordinate = coordinate
			best_distance = distance
	return best_coordinate


func _apply_saved_edits(region: VoxelRegion) -> void:
	var edits: Array = _edits_by_region.get(region.region_coordinate, [])
	var changed := false
	for edit_value in edits:
		var edit: Dictionary = edit_value
		if not region.set_voxel_local(
			int(edit["x"]), int(edit["y"]), int(edit["z"]), int(edit["material_id"])
		):
			if (
				region.get_voxel_local(int(edit["x"]), int(edit["y"]), int(edit["z"]))
				!= int(edit["material_id"])
			):
				save_writable = false
				_save_warning = (
					"A saved voxel edit exceeded the region safety limits. "
					+ "The original save was preserved."
				)
		else:
			changed = true
	if changed:
		region.rebuild_mesh()


func _register_edit(edit: Dictionary) -> void:
	var key := _edit_key(edit)
	_edit_records[key] = edit.duplicate(true)
	var coordinate := Vector2i(int(edit["region_x"]), int(edit["region_z"]))
	_rebuild_region_edit_list(coordinate)


func _rebuild_region_edit_list(coordinate: Vector2i) -> void:
	var region_edits: Array[Dictionary] = []
	for edit_value in _edit_records.values():
		var edit: Dictionary = edit_value
		if int(edit["region_x"]) == coordinate.x and int(edit["region_z"]) == coordinate.y:
			region_edits.append(edit)
	if region_edits.is_empty():
		_edits_by_region.erase(coordinate)
	else:
		_edits_by_region[coordinate] = region_edits


func _save_edits() -> Dictionary:
	return VoxelEditStore.save_edits(
		_save_path,
		str(world_index["world_id"]),
		int(world_index["region_size_voxels"]),
		_edit_records.values()
	)


func _rebuild_neighbors(coordinate: Vector2i, local_x: int, local_z: int) -> void:
	var coordinates := [coordinate]
	var width := int(world_index["region_size_voxels"])
	if local_x == 0:
		coordinates.append(coordinate + Vector2i(-1, 0))
	elif local_x == width - 1:
		coordinates.append(coordinate + Vector2i(1, 0))
	if local_z == 0:
		coordinates.append(coordinate + Vector2i(0, -1))
	elif local_z == width - 1:
		coordinates.append(coordinate + Vector2i(0, 1))
	for neighbor_coordinate in coordinates:
		if loaded_regions.has(neighbor_coordinate):
			(loaded_regions[neighbor_coordinate] as VoxelRegion).rebuild_mesh()


func _edit_key(edit: Dictionary) -> String:
	return "%d,%d,%d,%d,%d" % [edit["region_x"], edit["region_z"], edit["x"], edit["y"], edit["z"]]


func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
