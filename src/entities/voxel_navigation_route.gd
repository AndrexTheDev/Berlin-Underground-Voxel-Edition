class_name VoxelNavigationRoute
extends RefCounted

## Builds a bounded walkable patch from loaded voxel columns for imported-world patrols.
const PATCH_RADIUS_CELLS := 6
const MAX_PATCH_CELLS := (PATCH_RADIUS_CELLS * 2 + 1) * (PATCH_RADIUS_CELLS * 2 + 1)
const AGENT_HEIGHT_M := 1.7
const MAX_AGENT_RADIUS_M := 0.2
const MAX_CLIMB_M := 0.25
const MAX_SPAWN_HEIGHT_ERROR_M := 0.25
const MIN_PATROL_DISTANCE_M := 2.0
const NO_SURFACE := -2147483648
const CARDINAL_DIRECTIONS := [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]


static func create_patch(region: VoxelRegion, center: Vector3) -> Dictionary:
	if (
		not is_instance_valid(region)
		or region.is_queued_for_deletion()
		or not is_finite(center.x)
		or not is_finite(center.y)
		or not is_finite(center.z)
		or not is_finite(region.voxel_size_m)
		or region.voxel_size_m <= 0.0
		or region.region_width <= 0
		or region.region_depth <= 0
		or region.height <= 0
	):
		return _failure("navigation patch input is invalid")
	var local_center := region.to_local(center)
	var voxel_size := region.voxel_size_m
	var center_cell := Vector2i(
		int(floor(local_center.x / voxel_size)), int(floor(local_center.z / voxel_size))
	)
	if (
		center_cell.x < 0
		or center_cell.x >= region.region_width
		or center_cell.y < 0
		or center_cell.y >= region.region_depth
	):
		return _failure("resident spawn is outside its voxel region")

	var walkable_cells: Dictionary = {}
	var min_x := maxi(0, center_cell.x - PATCH_RADIUS_CELLS)
	var max_x := mini(region.region_width - 1, center_cell.x + PATCH_RADIUS_CELLS)
	var min_z := maxi(0, center_cell.y - PATCH_RADIUS_CELLS)
	var max_z := mini(region.region_depth - 1, center_cell.y + PATCH_RADIUS_CELLS)
	var clearance_voxels := maxi(1, int(ceil(AGENT_HEIGHT_M / voxel_size)))
	var water_material_id := int(VoxelWorldData.MATERIAL_IDS["water"])
	for z in range(min_z, max_z + 1):
		for x in range(min_x, max_x + 1):
			var surface_y := _surface_y(region, x, z)
			if surface_y == NO_SURFACE:
				continue
			var support_material := region.get_voxel_local(x, surface_y - 1, z)
			if support_material == 0 or support_material == water_material_id:
				continue
			var has_clearance := true
			for clearance in range(clearance_voxels):
				if region.get_voxel_local(x, surface_y + clearance, z) != 0:
					has_clearance = false
					break
			if has_clearance:
				walkable_cells[Vector2i(x, z)] = surface_y
	if not walkable_cells.has(center_cell):
		return _failure("resident spawn has no dry, clear walkable voxel column")
	var center_surface_y := int(walkable_cells[center_cell])
	if absf(float(center_surface_y) * voxel_size - local_center.y) > MAX_SPAWN_HEIGHT_ERROR_M:
		return _failure("resident spawn is not standing on its walkable voxel surface")

	var reachable_distances := _connected_cells(center_cell, walkable_cells, voxel_size)
	if reachable_distances.size() < 2:
		return _failure("resident spawn has no connected patrol area")
	var farthest_cell := center_cell
	for cell_value in reachable_distances:
		var cell: Vector2i = cell_value
		if int(reachable_distances[cell]) > int(reachable_distances[farthest_cell]):
			farthest_cell = cell
	var path_distance_m := float(reachable_distances[farthest_cell]) * voxel_size
	if path_distance_m < MIN_PATROL_DISTANCE_M:
		return _failure("connected patrol area is too small for a useful route")
	if reachable_distances.size() > MAX_PATCH_CELLS:
		return _failure("navigation patch exceeded its safe polygon limit")

	var navigation_mesh := NavigationMesh.new()
	navigation_mesh.agent_radius = minf(MAX_AGENT_RADIUS_M, voxel_size * 0.25)
	navigation_mesh.agent_height = AGENT_HEIGHT_M
	navigation_mesh.agent_max_climb = MAX_CLIMB_M
	var vertices := PackedVector3Array()
	var polygons: Array[PackedInt32Array] = []
	for cell_value in reachable_distances:
		var cell: Vector2i = cell_value
		var surface_y := int(walkable_cells[cell])
		var base_vertex := vertices.size()
		var left := float(cell.x) * voxel_size
		var right := float(cell.x + 1) * voxel_size
		var near_z := float(cell.y) * voxel_size
		var far_z := float(cell.y + 1) * voxel_size
		var floor_height := float(surface_y) * voxel_size
		vertices.append(Vector3(left, floor_height, near_z))
		vertices.append(Vector3(left, floor_height, far_z))
		vertices.append(Vector3(right, floor_height, far_z))
		vertices.append(Vector3(right, floor_height, near_z))
		polygons.append(
			PackedInt32Array([base_vertex, base_vertex + 1, base_vertex + 2, base_vertex + 3])
		)
	navigation_mesh.set_vertices(vertices)
	for polygon in polygons:
		navigation_mesh.add_polygon(polygon)
	var navigation_region := NavigationRegion3D.new()
	navigation_region.name = "ImportedVoxelNavigation"
	navigation_region.navigation_mesh = navigation_mesh
	var patrol_points: Array[Vector3] = [
		_world_cell_center(region, farthest_cell, int(walkable_cells[farthest_cell])),
		_world_cell_center(region, center_cell, int(walkable_cells[center_cell])),
	]
	return {
		"ok": true,
		"navigation_region": navigation_region,
		"patrol_points": patrol_points,
		"walkable_cell_count": reachable_distances.size(),
		"path_distance_m": path_distance_m,
	}


static func _surface_y(region: VoxelRegion, x: int, z: int) -> int:
	for absolute_y in range(region.base_y + region.height - 1, region.base_y - 1, -1):
		if region.get_voxel_local(x, absolute_y, z) != 0:
			return absolute_y + 1
	return NO_SURFACE


static func _connected_cells(
	start: Vector2i, walkable_cells: Dictionary, voxel_size: float
) -> Dictionary:
	var distances: Dictionary = {start: 0}
	var pending: Array[Vector2i] = [start]
	var next_index := 0
	while next_index < pending.size():
		var current := pending[next_index]
		next_index += 1
		for direction: Vector2i in CARDINAL_DIRECTIONS:
			var neighbor := current + direction
			if not walkable_cells.has(neighbor) or distances.has(neighbor):
				continue
			var height_delta := absf(
				float(int(walkable_cells[neighbor]) - int(walkable_cells[current])) * voxel_size
			)
			if height_delta > MAX_CLIMB_M:
				continue
			distances[neighbor] = int(distances[current]) + 1
			pending.append(neighbor)
	return distances


static func _world_cell_center(region: VoxelRegion, cell: Vector2i, surface_y: int) -> Vector3:
	return region.to_global(
		Vector3(
			(float(cell.x) + 0.5) * region.voxel_size_m,
			float(surface_y) * region.voxel_size_m,
			(float(cell.y) + 0.5) * region.voxel_size_m
		)
	)


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
