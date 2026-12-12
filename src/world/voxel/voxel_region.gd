class_name VoxelRegion
extends StaticBody3D

## Mutable runtime view of one BUVX region, with exposed-face mesh and static collision.
const MAX_HEIGHT_VOXELS := 512
const NO_SURFACE := -2147483648
const FACE_DIRECTIONS := [
	Vector3i(1, 0, 0),
	Vector3i(-1, 0, 0),
	Vector3i(0, 1, 0),
	Vector3i(0, -1, 0),
	Vector3i(0, 0, 1),
	Vector3i(0, 0, -1),
]
const FACE_CORNERS := [
	[Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(1, 1, 1), Vector3(1, 0, 1)],
	[Vector3(0, 0, 1), Vector3(0, 1, 1), Vector3(0, 1, 0), Vector3(0, 0, 0)],
	[Vector3(0, 1, 0), Vector3(0, 1, 1), Vector3(1, 1, 1), Vector3(1, 1, 0)],
	[Vector3(0, 0, 1), Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 1)],
	[Vector3(1, 0, 1), Vector3(1, 1, 1), Vector3(0, 1, 1), Vector3(0, 0, 1)],
	[Vector3(0, 0, 0), Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 0, 0)],
]
const FACE_NORMALS := [
	Vector3.RIGHT,
	Vector3.LEFT,
	Vector3.UP,
	Vector3.DOWN,
	Vector3.BACK,
	Vector3.FORWARD,
]

var region_coordinate := Vector2i.ZERO
var grid_origin := Vector2i.ZERO
var region_width := 0
var region_depth := 0
var base_y := 0
var height := 0
var voxel_size_m := 1.0
var voxels := PackedByteArray()
var world_manager: Node
var mesh_instance: MeshInstance3D
var collision_shape: CollisionShape3D
var _materials: Array[StandardMaterial3D] = []


func configure(
	decoded: Dictionary,
	manager: Node,
	coordinate: Vector2i,
	world_grid_origin: Vector2i,
	voxel_size: float
) -> void:
	world_manager = manager
	region_coordinate = coordinate
	grid_origin = world_grid_origin
	region_width = int(decoded["width"])
	region_depth = int(decoded["depth"])
	base_y = int(decoded["base_y"])
	height = int(decoded["height"])
	voxel_size_m = voxel_size
	var source_voxels: PackedByteArray = decoded["voxels"]
	voxels = source_voxels.duplicate()
	collision_layer = 1
	collision_mask = 1
	add_to_group("voxel_region")
	_create_materials()
	mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "VoxelMesh"
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mesh_instance)
	collision_shape = CollisionShape3D.new()
	collision_shape.name = "VoxelCollision"
	add_child(collision_shape)
	rebuild_mesh()


func get_voxel_local(x: int, absolute_y: int, z: int) -> int:
	if x < 0 or x >= region_width or z < 0 or z >= region_depth:
		return 0
	var local_y := absolute_y - base_y
	if local_y < 0 or local_y >= height:
		return 0
	var index := (local_y * region_depth + z) * region_width + x
	return int(voxels[index])


func set_voxel_local(x: int, absolute_y: int, z: int, material_id: int) -> bool:
	if x < 0 or x >= region_width or z < 0 or z >= region_depth:
		return false
	if material_id < 0 or material_id > VoxelRegionData.MAX_MATERIAL_ID:
		return false
	var current := get_voxel_local(x, absolute_y, z)
	if current == material_id:
		return false
	if absolute_y < base_y or absolute_y >= base_y + height:
		if material_id == 0 or not _extend_to_include_y(absolute_y):
			return false
	var local_y := absolute_y - base_y
	var index := (local_y * region_depth + z) * region_width + x
	voxels[index] = material_id
	rebuild_mesh()
	return true


func find_spawn_position(
	preferred_x: int, preferred_z: int, clearance_voxels: int = 2
) -> Dictionary:
	if region_width <= 0 or region_depth <= 0:
		return {"ok": false, "error": "region has no horizontal voxels"}
	var center_x := clampi(preferred_x, 0, region_width - 1)
	var center_z := clampi(preferred_z, 0, region_depth - 1)
	var max_radius := maxi(region_width, region_depth)
	for radius in range(max_radius):
		var first_x := maxi(0, center_x - radius)
		var last_x := mini(region_width - 1, center_x + radius)
		var first_z := maxi(0, center_z - radius)
		var last_z := mini(region_depth - 1, center_z + radius)
		for z in range(first_z, last_z + 1):
			for x in range(first_x, last_x + 1):
				if radius > 0 and maxi(absi(x - center_x), absi(z - center_z)) != radius:
					continue
				var top_surface_y := _highest_solid_surface(x, z)
				if top_surface_y == NO_SURFACE:
					continue
				var clear_column := true
				for clearance in range(maxi(clearance_voxels, 1)):
					if get_voxel_local(x, top_surface_y + clearance, z) != 0:
						clear_column = false
						break
				if not clear_column:
					continue
				var local_position := Vector3(
					(x + 0.5) * voxel_size_m, top_surface_y * voxel_size_m, (z + 0.5) * voxel_size_m
				)
				return {"ok": true, "local_position": local_position}
	return {"ok": false, "error": "no clear ground column was found in the starting region"}


func rebuild_mesh() -> void:
	if mesh_instance == null or collision_shape == null:
		return
	var vertices_by_material: Array = []
	var normals_by_material: Array = []
	vertices_by_material.resize(VoxelRegionData.MAX_MATERIAL_ID + 1)
	normals_by_material.resize(VoxelRegionData.MAX_MATERIAL_ID + 1)
	for material_id in range(VoxelRegionData.MAX_MATERIAL_ID + 1):
		vertices_by_material[material_id] = []
		normals_by_material[material_id] = []

	for local_y in range(height):
		var absolute_y := base_y + local_y
		for z in range(region_depth):
			for x in range(region_width):
				var material_id := get_voxel_local(x, absolute_y, z)
				if material_id == 0:
					continue
				for face_index in range(FACE_DIRECTIONS.size()):
					var direction: Vector3i = FACE_DIRECTIONS[face_index]
					if (
						_neighbor_material(
							x + direction.x, absolute_y + direction.y, z + direction.z
						)
						!= 0
					):
						continue
					_append_face(
						vertices_by_material[material_id],
						normals_by_material[material_id],
						x,
						absolute_y,
						z,
						FACE_CORNERS[face_index],
						FACE_NORMALS[face_index]
					)

	var mesh := ArrayMesh.new()
	for material_id in range(1, VoxelRegionData.MAX_MATERIAL_ID + 1):
		var material_vertices: Array = vertices_by_material[material_id]
		if material_vertices.is_empty():
			continue
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(material_vertices)
		arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array(normals_by_material[material_id])
		var surface_index := mesh.get_surface_count()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(surface_index, _materials[material_id])
	mesh_instance.mesh = mesh
	collision_shape.shape = mesh.create_trimesh_shape() if mesh.get_surface_count() > 0 else null


func _extend_to_include_y(absolute_y: int) -> bool:
	var new_base_y := mini(base_y, absolute_y)
	var old_top_exclusive := base_y + height
	var new_top_exclusive := maxi(old_top_exclusive, absolute_y + 1)
	var new_height := new_top_exclusive - new_base_y
	var horizontal_area := region_width * region_depth
	if (
		new_height > MAX_HEIGHT_VOXELS
		or horizontal_area * new_height > VoxelRegionData.MAX_UNCOMPRESSED_BYTES
	):
		return false
	var expanded := PackedByteArray()
	expanded.resize(horizontal_area * new_height)
	var vertical_offset := base_y - new_base_y
	for local_y in range(height):
		var old_start := local_y * horizontal_area
		var new_start := (local_y + vertical_offset) * horizontal_area
		for index in range(horizontal_area):
			expanded[new_start + index] = voxels[old_start + index]
	base_y = new_base_y
	height = new_height
	voxels = expanded
	return true


func _neighbor_material(x: int, absolute_y: int, z: int) -> int:
	if x >= 0 and x < region_width and z >= 0 and z < region_depth:
		return get_voxel_local(x, absolute_y, z)
	if world_manager != null and world_manager.has_method("get_voxel_at_global_grid"):
		return int(
			world_manager.call(
				"get_voxel_at_global_grid", grid_origin.x + x, absolute_y, grid_origin.y + z
			)
		)
	return 0


func _append_face(
	vertices: Array,
	normals: Array,
	x: int,
	absolute_y: int,
	z: int,
	corners: Array,
	normal: Vector3
) -> void:
	var face_vertices: Array[Vector3] = []
	for corner_value in corners:
		var corner: Vector3 = corner_value
		face_vertices.append(
			Vector3(
				(x + corner.x) * voxel_size_m,
				(absolute_y + corner.y) * voxel_size_m,
				(z + corner.z) * voxel_size_m
			)
		)
	for vertex_index in [0, 2, 1, 0, 3, 2]:
		vertices.append(face_vertices[vertex_index])
		normals.append(normal)


func _highest_solid_surface(x: int, z: int) -> int:
	for local_y in range(height - 1, -1, -1):
		if get_voxel_local(x, base_y + local_y, z) != 0:
			return base_y + local_y + 1
	return NO_SURFACE


func _create_materials() -> void:
	_materials.resize(VoxelRegionData.MAX_MATERIAL_ID + 1)
	var colors := [
		Color(0.0, 0.0, 0.0, 0.0),
		Color(0.63, 0.64, 0.62),
		Color(0.20, 0.23, 0.24),
		Color(0.56, 0.23, 0.16),
		Color(0.42, 0.27, 0.14),
		Color(0.24, 0.59, 0.72, 0.72),
		Color(0.34, 0.31, 0.22),
		Color(0.10, 0.38, 0.72, 0.84),
		Color(0.48, 0.32, 0.18),
	]
	for material_id in range(VoxelRegionData.MAX_MATERIAL_ID + 1):
		var material := StandardMaterial3D.new()
		material.albedo_color = colors[material_id]
		material.roughness = 1.0
		if material_id == 5 or material_id == 7:
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_materials[material_id] = material
