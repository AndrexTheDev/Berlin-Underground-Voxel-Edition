class_name DemoNavigationRoute
extends RefCounted

## Hand-authored navigation patch for patrols around the procedural demo street.
const ROUTE_HALF_WIDTH_M := 3.0
const ROUTE_HALF_DEPTH_M := 1.5
const MAX_CENTER_COORDINATE_M := 1000000.0
const PATROL_OFFSET_M := 2.0


static func create_region(center: Vector3) -> NavigationRegion3D:
	if not _is_safe_center(center):
		return null
	var nav_mesh := NavigationMesh.new()
	nav_mesh.agent_radius = 0.2
	nav_mesh.agent_height = 1.7
	nav_mesh.agent_max_climb = 0.25
	(
		nav_mesh
		. set_vertices(
			PackedVector3Array(
				[
					Vector3(-ROUTE_HALF_WIDTH_M, 0.0, -ROUTE_HALF_DEPTH_M),
					Vector3(-ROUTE_HALF_WIDTH_M, 0.0, ROUTE_HALF_DEPTH_M),
					Vector3(ROUTE_HALF_WIDTH_M, 0.0, ROUTE_HALF_DEPTH_M),
					Vector3(ROUTE_HALF_WIDTH_M, 0.0, -ROUTE_HALF_DEPTH_M),
				]
			)
		)
	)
	nav_mesh.add_polygon(PackedInt32Array([0, 1, 2, 3]))
	var region := NavigationRegion3D.new()
	region.name = "DemoStreetNavigation"
	region.position = center
	region.navigation_mesh = nav_mesh
	return region


static func create_patrol_points(center: Vector3) -> Array[Vector3]:
	if not _is_safe_center(center):
		return []
	return [
		center + Vector3(-PATROL_OFFSET_M, 0.0, 0.0),
		center + Vector3(PATROL_OFFSET_M, 0.0, 0.0),
	]


static func _is_safe_center(center: Vector3) -> bool:
	return (
		is_finite(center.x)
		and is_finite(center.y)
		and is_finite(center.z)
		and absf(center.x) <= MAX_CENTER_COORDINATE_M - ROUTE_HALF_WIDTH_M
		and absf(center.y) <= MAX_CENTER_COORDINATE_M
		and absf(center.z) <= MAX_CENTER_COORDINATE_M - ROUTE_HALF_DEPTH_M
	)
