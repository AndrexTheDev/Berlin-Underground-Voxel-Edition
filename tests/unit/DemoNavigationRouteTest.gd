class_name DemoNavigationRouteTest
extends GdUnitTestSuite

const DemoRoute = preload("res://src/entities/demo_navigation_route.gd")


func test_demo_route_builds_a_bounded_navigation_polygon_and_patrol_points() -> void:
	var center := Vector3(20.5, 3.0, 16.5)
	var region := DemoRoute.create_region(center)
	assert_bool(region != null).is_true()
	var navigation_mesh := region.navigation_mesh
	assert_int(navigation_mesh.get_polygon_count()).is_equal(1)
	assert_int(navigation_mesh.get_vertices().size()).is_equal(4)
	var points := DemoRoute.create_patrol_points(center)
	assert_int(points.size()).is_equal(2)
	assert_bool(points[0].is_equal_approx(center + Vector3(-2.0, 0.0, 0.0))).is_true()
	assert_bool(points[1].is_equal_approx(center + Vector3(2.0, 0.0, 0.0))).is_true()
	region.free()


func test_route_rejects_non_finite_or_unbounded_centers() -> void:
	assert_bool(DemoRoute.create_region(Vector3(INF, 0.0, 0.0)) == null).is_true()
	assert_bool(DemoRoute.create_patrol_points(Vector3(1000001.0, 0.0, 0.0)).is_empty()).is_true()
	assert_bool(DemoRoute.create_region(Vector3(999998.0, 0.0, 0.0)) == null).is_true()
