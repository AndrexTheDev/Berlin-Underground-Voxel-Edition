class_name VoxelNavigationRoute
extends RefCounted

## Builds bounded walkable voxel patches for imported-world patrols.
const PATCH_RADIUS_CELLS := 6
const MAX_PATCH_CELLS := (PATCH_RADIUS_CELLS * 2 + 1) * (PATCH_RADIUS_CELLS * 2 + 1)
const MULTI_REGION_MAX_RADIUS_CELLS := 18
const MAX_MULTIREGION_PATCH_CELLS := (
	(MULTI_REGION_MAX_RADIUS_CELLS * 2 + 1) * (MULTI_REGION_MAX_RADIUS_CELLS * 2 + 1)
)
const AGENT_HEIGHT_M := 1.7
const MAX_AGENT_RADIUS_M := 0.2
const MAX_CLIMB_M := 0.25
const MAX_SPAWN_HEIGHT_ERROR_M := 0.25
const MIN_PATROL_DISTANCE_M := 2.0
const NO_SURFACE := -2147483648
const CARDINAL_DIRECTIONS := [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]


static func create_patch(region: VoxelRegion, center: Vector3) -> Dictionary:
	if not _is_valid_region(region):
		return _failure("navigation patch input is invalid")
	return _create_patch(
		{region.region_coordinate: region},
		region.region_coordinate,
		center,
		PATCH_RADIUS_CELLS,
		MAX_PATCH_CELLS
	)


static func required_region_coordinates(region: VoxelRegion, center: Vector3) -> Array[Vector2i]:
	var coordinates: Array[Vector2i] = []
	if not _is_valid_region(region):
		return coordinates
	var local_center := region.to_local(center)
	if not is_finite(local_center.x) or not is_finite(local_center.z):
		return coordinates
	var center_cell := Vector2i(
		int(floor(local_center.x / region.voxel_size_m)),
		int(floor(local_center.z / region.voxel_size_m))
	)
	if (
		center_cell.x < 0
		or center_cell.x >= region.region_width
		or center_cell.y < 0
		or center_cell.y >= region.region_depth
	):
		return coordinates
	var radius := _multiregion_radius(region)
	var first_region_x := _floor_div(center_cell.x - radius, region.region_width)
	var last_region_x := _floor_div(center_cell.x + radius, region.region_width)
	var first_region_z := _floor_div(center_cell.y - radius, region.region_depth)
	var last_region_z := _floor_div(center_cell.y + radius, region.region_depth)
	for region_z in range(first_region_z, last_region_z + 1):
		for region_x in range(first_region_x, last_region_x + 1):
			coordinates.append(region.region_coordinate + Vector2i(region_x, region_z))
	return coordinates


static func create_multiregion_patch(
	regions: Dictionary, center_region_coordinate: Vector2i, center: Vector3
) -> Dictionary:
	var home_region := regions.get(center_region_coordinate) as VoxelRegion
	if not _is_valid_region(home_region):
		return _failure("multi-region navigation patch has no valid home region")
	var radius := _multiregion_radius(home_region)
	return _create_patch(
		regions, center_region_coordinate, center, radius, MAX_MULTIREGION_PATCH_CELLS
	)


static func _create_patch(
	regions: Dictionary,
	center_region_coordinate: Vector2i,
	center: Vector3,
	radius: int,
	max_patch_cells: int
) -> Dictionary:
	var home_region := regions.get(center_region_coordinate) as VoxelRegion
	if (
		not _is_valid_region(home_region)
		or not is_finite(center.x)
		or not is_finite(center.y)
		or not is_finite(center.z)
	):
		return _failure("navigation patch input is invalid")
	for coordinate_value in regions:
		var coordinate: Vector2i = coordinate_value
		var candidate_region := regions[coordinate] as VoxelRegion
		if (
			not _is_valid_region(candidate_region)
			or candidate_region.region_coordinate != coordinate
		):
			return _failure("navigation patch contains an invalid region")
		if (
			candidate_region.region_width != home_region.region_width
			or candidate_region.region_depth != home_region.region_depth
			or not is_equal_approx(candidate_region.voxel_size_m, home_region.voxel_size_m)
		):
			return _failure("navigation patch regions use incompatible voxel grids")

	var local_center := home_region.to_local(center)
	var voxel_size := home_region.voxel_size_m
	var center_cell := Vector2i(
		int(floor(local_center.x / voxel_size)), int(floor(local_center.z / voxel_size))
	)
	if (
		center_cell.x < 0
		or center_cell.x >= home_region.region_width
		or center_cell.y < 0
		or center_cell.y >= home_region.region_depth
	):
		return _failure("resident spawn is outside its voxel region")

	var walkable_cells: Dictionary = {}
	var cell_regions: Dictionary = {}
	var cell_bounds_by_region: Dictionary = {}
	var min_x := center_cell.x - radius
	var max_x := center_cell.x + radius
	var min_z := center_cell.y - radius
	var max_z := center_cell.y + radius
	var clearance_voxels := maxi(1, int(ceil(AGENT_HEIGHT_M / voxel_size)))
	var water_material_id := int(VoxelWorldData.MATERIAL_IDS["water"])
	for grid_z in range(min_z, max_z + 1):
		var region_offset_z := _floor_div(grid_z, home_region.region_depth)
		var local_z := grid_z - region_offset_z * home_region.region_depth
		for grid_x in range(min_x, max_x + 1):
			var region_offset_x := _floor_div(grid_x, home_region.region_width)
			var local_x := grid_x - region_offset_x * home_region.region_width
			var coordinate := center_region_coordinate + Vector2i(region_offset_x, region_offset_z)
			var source_region := regions.get(coordinate) as VoxelRegion
			if source_region == null:
				continue
			_include_cell_bounds(cell_bounds_by_region, coordinate, Vector2i(local_x, local_z))
			var surface_y := _surface_y(source_region, local_x, local_z)
			if surface_y == NO_SURFACE:
				continue
			var support_material := source_region.get_voxel_local(local_x, surface_y - 1, local_z)
			if support_material == 0 or support_material == water_material_id:
				continue
			var has_clearance := true
			for clearance in range(clearance_voxels):
				if source_region.get_voxel_local(local_x, surface_y + clearance, local_z) != 0:
					has_clearance = false
					break
			if has_clearance:
				var cell := Vector2i(grid_x, grid_z)
				walkable_cells[cell] = surface_y
				cell_regions[cell] = source_region
	var home_cell := center_cell
	if not walkable_cells.has(home_cell):
		return _failure("resident spawn has no dry, clear walkable voxel column")
	var center_surface_y := int(walkable_cells[home_cell])
	if absf(float(center_surface_y) * voxel_size - local_center.y) > MAX_SPAWN_HEIGHT_ERROR_M:
		return _failure("resident spawn is not standing on its walkable voxel surface")

	var reachable_distances := _connected_cells(home_cell, walkable_cells, voxel_size)
	if reachable_distances.size() < 2:
		return _failure("resident spawn has no connected patrol area")
	if reachable_distances.size() > max_patch_cells:
		return _failure("navigation patch exceeded its safe polygon limit")
	var farthest_cell := home_cell
	var farthest_external_cell := home_cell
	for cell_value in reachable_distances:
		var cell: Vector2i = cell_value
		var distance := int(reachable_distances[cell])
		if distance > int(reachable_distances[farthest_cell]):
			farthest_cell = cell
		var cell_region: VoxelRegion = cell_regions[cell]
		if (
			cell_region.region_coordinate != center_region_coordinate
			and distance > int(reachable_distances[farthest_external_cell])
		):
			farthest_external_cell = cell
	var path_distance_m := float(reachable_distances[farthest_cell]) * voxel_size
	if path_distance_m < MIN_PATROL_DISTANCE_M:
		return _failure("connected patrol area is too small for a useful route")
	if (
		farthest_external_cell != home_cell
		and float(reachable_distances[farthest_external_cell]) * voxel_size >= MIN_PATROL_DISTANCE_M
	):
		farthest_cell = farthest_external_cell

	var navigation_mesh := NavigationMesh.new()
	navigation_mesh.agent_radius = minf(MAX_AGENT_RADIUS_M, voxel_size * 0.25)
	navigation_mesh.agent_height = AGENT_HEIGHT_M
	navigation_mesh.agent_max_climb = MAX_CLIMB_M
	var vertices := PackedVector3Array()
	var polygons: Array[PackedInt32Array] = []
	for cell_value in reachable_distances:
		var cell: Vector2i = cell_value
		var source_region: VoxelRegion = cell_regions[cell]
		var source_local_cell := _source_local_cell(home_region, source_region, cell)
		var base_vertex := vertices.size()
		var floor_height := float(int(walkable_cells[cell])) * voxel_size
		var corners := [
			Vector3(
				source_local_cell.x * voxel_size, floor_height, source_local_cell.y * voxel_size
			),
			Vector3(
				source_local_cell.x * voxel_size,
				floor_height,
				(source_local_cell.y + 1) * voxel_size
			),
			Vector3(
				(source_local_cell.x + 1) * voxel_size,
				floor_height,
				(source_local_cell.y + 1) * voxel_size
			),
			Vector3(
				(source_local_cell.x + 1) * voxel_size,
				floor_height,
				source_local_cell.y * voxel_size
			),
		]
		for corner: Vector3 in corners:
			vertices.append(home_region.to_local(source_region.to_global(corner)))
		polygons.append(
			PackedInt32Array([base_vertex, base_vertex + 1, base_vertex + 2, base_vertex + 3])
		)
	navigation_mesh.set_vertices(vertices)
	for polygon in polygons:
		navigation_mesh.add_polygon(polygon)
	var navigation_region := NavigationRegion3D.new()
	navigation_region.name = "ImportedVoxelNavigation"
	navigation_region.navigation_mesh = navigation_mesh
	var target_region: VoxelRegion = cell_regions[farthest_cell]
	var patrol_points: Array[Vector3] = [
		_world_cell_center(
			target_region,
			_source_local_cell(home_region, target_region, farthest_cell),
			int(walkable_cells[farthest_cell])
		),
		_world_cell_center(home_region, home_cell, center_surface_y),
	]
	return {
		"ok": true,
		"navigation_region": navigation_region,
		"patrol_points": patrol_points,
		"walkable_cell_count": reachable_distances.size(),
		"path_distance_m": path_distance_m,
		"cell_bounds": Rect2i(min_x, min_z, max_x - min_x + 1, max_z - min_z + 1),
		"cell_bounds_by_region": cell_bounds_by_region,
		"region_count": cell_bounds_by_region.size(),
	}


static func _source_local_cell(
	home_region: VoxelRegion, source_region: VoxelRegion, grid_cell: Vector2i
) -> Vector2i:
	var region_offset := source_region.region_coordinate - home_region.region_coordinate
	return Vector2i(
		grid_cell.x - region_offset.x * home_region.region_width,
		grid_cell.y - region_offset.y * home_region.region_depth
	)


static func _include_cell_bounds(
	bounds_by_region: Dictionary, coordinate: Vector2i, local_cell: Vector2i
) -> void:
	if not bounds_by_region.has(coordinate):
		bounds_by_region[coordinate] = Rect2i(local_cell, Vector2i.ONE)
		return
	var bounds: Rect2i = bounds_by_region[coordinate]
	bounds_by_region[coordinate] = bounds.expand(local_cell)


static func _multiregion_radius(region: VoxelRegion) -> int:
	return mini(MULTI_REGION_MAX_RADIUS_CELLS, mini(region.region_width, region.region_depth))


static func _floor_div(value: int, divisor: int) -> int:
	return int(floor(float(value) / float(divisor)))


static func _is_valid_region(region: VoxelRegion) -> bool:
	return (
		is_instance_valid(region)
		and not region.is_queued_for_deletion()
		and is_finite(region.voxel_size_m)
		and region.voxel_size_m > 0.0
		and region.region_width > 0
		and region.region_depth > 0
		and region.height > 0
	)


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
