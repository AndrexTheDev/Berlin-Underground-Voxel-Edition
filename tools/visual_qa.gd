extends SceneTree

const DEMO_INDEX_PATH := "res://assets/demo_world/region_index.json"
const DEMO_WORLD_ID := "demo-city-square-v1"
const WORKBENCH_MATERIAL_ID := 8
const PLAYER_CLEARANCE_M := 0.08
const MIN_LUMINANCE_SPREAD := 0.025
const MIN_MEAN_LUMINANCE := 0.02
const DEFAULT_OUTPUT_DIRECTORY := "res://artifacts/visual_qa"

var _output_directory := DEFAULT_OUTPUT_DIRECTORY
var _expected_size := Vector2i(1280, 720)
var _movie_path := ""
var _movie_frames := 0
var _debug_overlays := false
var _run_id := ""
var _temp_save_directory := ""
var _temp_save_absolute_directory := ""
var _world_scene: Node3D
var _voxel_world: VoxelWorld
var _player: PlayerController
var _resident: NpcAgent
var _vehicle: VehicleController
var _capture_camera: Camera3D
var _overlay_label: Label
var _workbench_position := Vector3(18.5, 3.5, 20.5)
var _workbench_placed := false
var _run_started_frame := 0
var _failures: Array[String] = []
var _checkpoint_records: Array[Dictionary] = []
var _finished := false


func _initialize() -> void:
	_run_id = "%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	_run_started_frame = Engine.get_frames_drawn()
	call_deferred("_run")


# gdlint: disable=max-returns
func _run() -> void:
	if not _parse_arguments():
		_finish(2)
		return
	if not _prepare_output_directory():
		_finish(2)
		return
	if not _prepare_temporary_save_directory():
		_finish(2)
		return

	var packed_scene := load("res://scenes/world.tscn") as PackedScene
	if packed_scene == null:
		_fail("Could not load res://scenes/world.tscn.")
		_finish(1)
		return
	_world_scene = packed_scene.instantiate() as Node3D
	if _world_scene == null:
		_fail("The playable world scene did not instantiate as Node3D.")
		_finish(1)
		return
	_voxel_world = _world_scene.get_node_or_null("VoxelWorld") as VoxelWorld
	if _voxel_world == null:
		_fail("The playable world scene has no VoxelWorld node.")
		_finish(1)
		return
	_voxel_world.index_path = DEMO_INDEX_PATH
	_voxel_world.save_directory = _temp_save_directory
	var launch_config := root.get_node_or_null("WorldLaunchConfig")
	if launch_config != null:
		launch_config.set("next_index_path", DEMO_INDEX_PATH)
	root.add_child(_world_scene)
	_set_simulation_paused()
	await _wait_for_render_frames(3)

	if not _voxel_world.world_ready or _voxel_world.loaded_regions.is_empty():
		_fail("The demo BUVX world did not load into the runtime voxel system.")
		_finish(1)
		return
	_player = _world_scene.get_node_or_null("Player") as PlayerController
	_resident = _world_scene.get_node_or_null("Resident") as NpcAgent
	_vehicle = _world_scene.get_node_or_null("Vehicle") as VehicleController
	if _player == null or _resident == null or _vehicle == null:
		_fail("The player, resident NPC, or vehicle is missing from the loaded world.")
		_finish(1)
		return
	var hud := _world_scene.get_node_or_null("HUD") as CanvasLayer
	if hud != null:
		hud.visible = false
	_capture_camera = Camera3D.new()
	_capture_camera.name = "VisualQaCamera"
	_capture_camera.fov = 58.0
	_capture_camera.near = 0.05
	_world_scene.add_child(_capture_camera)
	_capture_camera.make_current()
	if _debug_overlays:
		_create_debug_overlay()

	var region := _voxel_world.loaded_regions.get(Vector2i.ZERO) as VoxelRegion
	if region == null:
		_fail("The expected demo region at coordinate 0,0 was not loaded.")
		_finish(1)
		return
	_check_scene_scale_contract()
	_check_player_spawn_contact()
	_prepare_npc_region_edge(region)
	_check_npc_ground_contact()
	var initial_wheel_contact_passed := _check_vehicle_wheel_contact()
	if not _place_workbench():
		_finish(1)
		return
	await _wait_for_render_frames(2)
	_check_workbench_ground_contact()

	var player_camera := _player.camera
	var spawn_target := player_camera.global_position - player_camera.global_transform.basis.z * 8.0
	await _capture_checkpoint(
		"player_spawn",
		player_camera.global_position,
		spawn_target,
		{
			"focus": "first-person world framing at the safe spawn",
			"player_origin": _vector3_record(_player.global_position),
		}
	)

	var npc_focus := _resident.global_position + Vector3(0.0, 0.85, 0.0)
	await _capture_checkpoint(
		"npc_region_edge",
		_resident.global_position + Vector3(-2.8, 1.8, 2.5),
		npc_focus,
		{
			"region_coordinate": [region.region_coordinate.x, region.region_coordinate.y],
			"region_edge_x": region.global_position.x + region.region_width * region.voxel_size_m,
			"npc_origin": _vector3_record(_resident.global_position),
			"ground_contact": true,
		}
	)

	var wheel_animation_passed := _animate_vehicle_wheels()
	var wheel_contact_passed := _check_vehicle_wheel_contact()
	var vehicle_target := _vehicle.global_position + Vector3(0.0, 0.8, 0.0)
	await _capture_checkpoint(
		"vehicle_wheels",
		_vehicle.global_position + Vector3(3.1, 2.2, 3.8),
		vehicle_target,
		{
			"vehicle_origin": _vector3_record(_vehicle.global_position),
			"wheel_count": _vehicle.find_children("wheel-*", "MeshInstance3D", true, false).size(),
			"wheel_contact": initial_wheel_contact_passed and wheel_contact_passed,
			"wheel_animation_passed": wheel_animation_passed,
			"odometer_m": _vehicle.odometer_m,
		}
	)

	await _capture_checkpoint(
		"runtime_workbench",
		_workbench_position + Vector3(2.2, 2.2, 3.0),
		_workbench_position + Vector3(0.0, 0.35, 0.0),
		{
			"workbench_position": _vector3_record(_workbench_position),
			"material_id": WORKBENCH_MATERIAL_ID,
			"ground_contact": true,
		}
	)

	await _capture_courtyard_transition()
	await _capture_backroom_transition()
	await _capture_kiosk_transition()

	_remove_workbench()
	await _wait_for_render_frames(2)
	if _movie_frames > 0:
		await _hold_movie_frames()
	_finish(0 if _failures.is_empty() else 1)


# gdlint: disable=max-returns
func _parse_arguments() -> bool:
	var arguments := OS.get_cmdline_user_args()
	for argument in arguments:
		if argument == "--debug-overlays":
			_debug_overlays = true
		elif argument.begins_with("--output-dir="):
			_output_directory = argument.trim_prefix("--output-dir=")
		elif argument.begins_with("--expected-size="):
			var resolution_value := argument.trim_prefix("--expected-size=")
			var dimensions := resolution_value.split("x", false)
			if (
				dimensions.size() != 2
				or not dimensions[0].is_valid_int()
				or not dimensions[1].is_valid_int()
			):
				_fail("--expected-size must use WIDTHxHEIGHT, for example 1280x720.")
				return false
			_expected_size = Vector2i(dimensions[0].to_int(), dimensions[1].to_int())
		elif argument.begins_with("--movie-path="):
			_movie_path = argument.trim_prefix("--movie-path=")
		elif argument.begins_with("--movie-frames="):
			var frame_value := argument.trim_prefix("--movie-frames=")
			if not frame_value.is_valid_int():
				_fail("--movie-frames must be a positive integer.")
				return false
			_movie_frames = frame_value.to_int()
		else:
			_fail("Unknown visual QA option: %s" % argument)
			return false

	if (
		_expected_size.x < 320
		or _expected_size.y < 240
		or _expected_size.x > 4096
		or _expected_size.y > 4096
	):
		_fail("Capture dimensions must be between 320x240 and 4096x4096.")
		return false
	if _movie_frames < 0 or _movie_frames > 600:
		_fail("--movie-frames must be between 1 and 600 when enabled.")
		return false
	if _movie_frames > 0 and _movie_path.is_empty():
		_fail("Movie mode requires --movie-path=<prepared output file>.")
		return false
	return true


func _prepare_output_directory() -> bool:
	var absolute_directory := _globalize_path(_output_directory)
	if absolute_directory.is_empty():
		_fail("The visual QA output directory is invalid.")
		return false
	var error := DirAccess.make_dir_recursive_absolute(absolute_directory)
	if error != OK:
		_fail("Could not create visual QA output directory: %s" % error_string(error))
		return false
	_output_directory = absolute_directory
	return true


func _prepare_temporary_save_directory() -> bool:
	_temp_save_directory = "user://visual_qa_%s" % _run_id
	_temp_save_absolute_directory = _globalize_path(_temp_save_directory)
	if DirAccess.dir_exists_absolute(_temp_save_absolute_directory):
		_fail("Temporary save directory already exists; refusing to reuse it.")
		return false
	var error := DirAccess.make_dir_recursive_absolute(_temp_save_absolute_directory)
	if error != OK:
		_fail("Could not create isolated visual QA save directory: %s" % error_string(error))
		return false
	return true


func _set_simulation_paused() -> void:
	var clock := _world_scene.get_node_or_null("WorldClock") as WorldClock
	if clock != null:
		clock.set_paused(true)
	for node_path in ["Player", "Resident", "Vehicle"]:
		var entity := _world_scene.get_node_or_null(node_path)
		if entity != null:
			entity.set_physics_process(false)
	var interactor := _world_scene.get_node_or_null("Player/VoxelInteractor")
	if interactor != null:
		interactor.set_process(false)
		interactor.set_physics_process(false)
		interactor.set_process_unhandled_input(false)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _check_scene_scale_contract() -> void:
	for entity in [_player, _resident, _vehicle]:
		if not entity.scale.is_equal_approx(Vector3.ONE):
			_fail("Physics body %s has a non-unit root scale." % entity.name)
		for child in entity.get_children():
			if child is CollisionShape3D and not child.scale.is_equal_approx(Vector3.ONE):
				_fail("Collision shape %s/%s has a non-unit scale." % [entity.name, child.name])


func _check_player_spawn_contact() -> void:
	var hit := _ground_hit(_player.global_position)
	if hit.is_empty():
		_fail("The player spawn has no ray-query hit on the voxel floor.")
		return
	var floor_y := _hit_y(hit)
	if absf(floor_y - _player.global_position.y) > PLAYER_CLEARANCE_M:
		_fail(
			(
				"The player origin is not on the detected voxel surface (Y=%.3f vs %.3f)."
				% [
					_player.global_position.y,
					floor_y,
				]
			)
		)


func _prepare_npc_region_edge(region: VoxelRegion) -> void:
	var region_east_edge: float = (
		region.global_position.x + region.region_width * region.voxel_size_m
	)
	var capsule_node := _resident.get_node_or_null("CollisionShape3D") as CollisionShape3D
	var capsule := capsule_node.shape as CapsuleShape3D if capsule_node != null else null
	if capsule == null:
		_fail("The NPC has no capsule collision shape for the region-edge checkpoint.")
		return
	var edge_clearance := maxf(0.05, capsule.radius + 0.05)
	_resident.global_position = Vector3(
		region_east_edge - edge_clearance, _player.global_position.y, 16.5
	)
	_resident.rotation.y = deg_to_rad(90.0)
	_resident.velocity = Vector3.ZERO
	_resident.force_update_transform()


func _check_npc_ground_contact() -> void:
	var hit := _ground_hit(_resident.global_position)
	if hit.is_empty():
		_fail("The NPC at the region boundary has no floor ray-query hit.")
		return
	var floor_y := _hit_y(hit)
	if absf(floor_y - _resident.global_position.y) > PLAYER_CLEARANCE_M:
		_fail("NPC feet are not ground-aligned at the region boundary.")


func _check_vehicle_wheel_contact() -> bool:
	var passed := true
	var wheel_nodes := _vehicle.find_children("wheel-*", "MeshInstance3D", true, false)
	if wheel_nodes.size() != 4:
		_fail("The vehicle visual QA checkpoint expects four imported named wheel meshes.")
		return false
	for wheel_value in wheel_nodes:
		var wheel := wheel_value as MeshInstance3D
		if wheel == null or wheel.mesh == null:
			_fail("An imported vehicle wheel has no render mesh.")
			passed = false
			continue
		var hit := _ground_hit(wheel.global_position)
		if hit.is_empty():
			_fail("Vehicle wheel %s has no ground ray-query hit." % wheel.name)
			passed = false
			continue
		var tire_bottom := wheel.global_position.y - 0.3
		var floor_y := _hit_y(hit)
		if absf(tire_bottom - floor_y) > PLAYER_CLEARANCE_M:
			_fail("Vehicle wheel %s is not visually aligned with the voxel ground." % wheel.name)
			passed = false
	return passed


func _animate_vehicle_wheels() -> bool:
	var wheel_nodes := _vehicle.find_children("wheel-*", "MeshInstance3D", true, false)
	if wheel_nodes.size() != 4:
		_fail("The vehicle animation checkpoint expects four imported named wheel meshes.")
		return false
	var original_transforms: Array[Transform3D] = []
	for wheel_value in wheel_nodes:
		var wheel := wheel_value as MeshInstance3D
		if wheel == null or wheel.mesh == null:
			_fail("An imported vehicle wheel cannot be animated because it has no mesh.")
			return false
		original_transforms.append(wheel.transform)

	_vehicle._animate_wheels(2.0, 0.25)
	var changed_count := 0
	for index in range(wheel_nodes.size()):
		var wheel := wheel_nodes[index] as MeshInstance3D
		if wheel != null and not wheel.transform.is_equal_approx(original_transforms[index]):
			changed_count += 1
		else:
			_fail(
				"Vehicle physics is not animating imported wheel %s." % str(wheel_nodes[index].name)
			)
	return changed_count == wheel_nodes.size()


func _place_workbench() -> bool:
	var result := _voxel_world.try_edit_voxel(_workbench_position, WORKBENCH_MATERIAL_ID)
	if not bool(result.get("ok", false)):
		_fail(
			(
				"Could not place the temporary workbench via try_edit_voxel(): %s"
				% str(result.get("error", "unknown edit error"))
			)
		)
		return false
	_workbench_placed = true
	if _voxel_world.get_voxel_at_world(_workbench_position) != WORKBENCH_MATERIAL_ID:
		_fail("The workbench material is not present at its requested runtime cell.")
		return false
	if _voxel_world.get_voxel_at_world(_workbench_position - Vector3.UP) == 0:
		_fail("The runtime workbench has no supporting ground voxel beneath it.")
		return false
	return true


func _check_workbench_ground_contact() -> void:
	var support_sample := _workbench_position + Vector3(0.6, 0.0, 0.0)
	var hit := _ground_hit(support_sample)
	if hit.is_empty():
		_fail("The workbench's adjacent floor has no collision ray-query hit.")
		return
	var floor_y := _hit_y(hit)
	if absf(floor_y - (_workbench_position.y - 0.5)) > PLAYER_CLEARANCE_M:
		_fail("The workbench block is not aligned with the ground voxel surface.")


func _capture_courtyard_transition() -> void:
	var router := _world_scene.get_node_or_null("CourtyardTransition") as InteriorTransitionRouter
	if router == null or not router.enabled:
		_fail("The demo courtyard transition router is not enabled.")
		return
	var exterior_marker := router.get_node("FirstInteraction") as Marker3D
	var exterior_camera := exterior_marker.global_position + Vector3(0.0, 1.65, -0.3)
	await _capture_checkpoint(
		"courtyard_threshold_exterior",
		exterior_camera,
		Vector3(8.5, 4.1, 5.4),
		{"transition": "exterior -> courtyard", "space_id_before": "world:exterior"}
	)
	_player.global_transform = exterior_marker.global_transform
	_world_scene.call("_toggle_interior_transition")
	if _player.current_space_id != "interior:demo:courtyard":
		_fail("Visual QA could not enter the demo courtyard transition.")
		return
	var courtyard_camera := Vector3(9.4, 4.55, 8.3)
	await _capture_checkpoint(
		"courtyard_threshold_interior",
		courtyard_camera,
		Vector3(8.5, 4.05, 4.4),
		{
			"transition": "entered courtyard",
			"space_id_after": _player.current_space_id,
		}
	)


func _capture_backroom_transition() -> void:
	var router := _world_scene.get_node_or_null("BackroomTransition") as InteriorTransitionRouter
	if router == null or not router.enabled:
		_fail("The demo backroom transition router is not enabled.")
		return
	var entry_marker := router.get_node("FirstInteraction") as Marker3D
	_player.global_transform = entry_marker.global_transform
	_world_scene.call("_toggle_interior_transition")
	if _player.current_space_id != "interior:demo:backroom":
		_fail("Visual QA could not enter the demo backroom transition.")
		return
	await _capture_checkpoint(
		"backroom_doorway",
		Vector3(6.5, 4.55, 6.35),
		Vector3(6.5, 4.15, 8.55),
		{
			"transition": "courtyard -> backroom",
			"space_id_after": _player.current_space_id,
		}
	)
	var backroom_exit := router.get_node("SecondInteraction") as Marker3D
	_player.global_transform = backroom_exit.global_transform
	_world_scene.call("_toggle_interior_transition")
	if _player.current_space_id != "interior:demo:courtyard":
		_fail("Visual QA could not return from the backroom to the courtyard.")
		return
	var courtyard_router := _world_scene.get_node("CourtyardTransition") as InteriorTransitionRouter
	var courtyard_exit := courtyard_router.get_node("SecondInteraction") as Marker3D
	_player.global_transform = courtyard_exit.global_transform
	_world_scene.call("_toggle_interior_transition")
	if _player.current_space_id != "world:exterior":
		_fail("Visual QA could not return from the courtyard to the exterior.")


func _capture_kiosk_transition() -> void:
	var router := _world_scene.get_node_or_null("KioskTransition") as InteriorTransitionRouter
	if router == null or not router.enabled:
		_fail("The demo kiosk transition router is not enabled.")
		return
	var exterior_marker := router.get_node("FirstInteraction") as Marker3D
	_player.global_transform = exterior_marker.global_transform
	await _capture_checkpoint(
		"kiosk_threshold_exterior",
		exterior_marker.global_position + Vector3(0.0, 1.65, 0.35),
		Vector3(24.5, 4.15, 10.0),
		{"transition": "exterior -> kiosk", "space_id_before": "world:exterior"}
	)
	_world_scene.call("_toggle_interior_transition")
	if _player.current_space_id != "interior:demo:kiosk":
		_fail("Visual QA could not enter the standalone kiosk transition.")
		return
	await _capture_checkpoint(
		"kiosk_threshold_interior",
		Vector3(23.7, 4.5, 9.4),
		Vector3(24.5, 4.1, 12.8),
		{"transition": "entered kiosk", "space_id_after": _player.current_space_id}
	)
	var kiosk_exit := router.get_node("SecondInteraction") as Marker3D
	_player.global_transform = kiosk_exit.global_transform
	_world_scene.call("_toggle_interior_transition")
	if _player.current_space_id != "world:exterior":
		_fail("Visual QA could not return from the kiosk to the exterior.")


func _capture_checkpoint(
	checkpoint_name: String,
	camera_position: Vector3,
	target_position: Vector3,
	metadata: Dictionary = {}
) -> void:
	var failure_count_before := _failures.size()
	_capture_camera.global_position = camera_position
	_capture_camera.look_at(target_position, Vector3.UP)
	_capture_camera.make_current()
	_capture_camera.force_update_transform()
	if _overlay_label != null:
		_overlay_label.text = _overlay_text(checkpoint_name, target_position)
	await _wait_for_render_frames(2)

	var record: Dictionary = {
		"name": checkpoint_name,
		"target": _vector3_record(target_position),
		"camera_position": _vector3_record(_capture_camera.global_position),
		"metadata": metadata,
		"ok": false,
	}
	var viewport := root.get_viewport()
	if viewport == null or viewport.get_texture() == null:
		_fail("Capture %s has no rendered viewport texture." % checkpoint_name)
		_checkpoint_records.append(record)
		return
	var image := viewport.get_texture().get_image()
	if image == null or image.is_empty() or image.get_width() <= 0 or image.get_height() <= 0:
		_fail("Capture %s returned an empty image." % checkpoint_name)
		_checkpoint_records.append(record)
		return
	var actual_size := Vector2i(image.get_width(), image.get_height())
	record["resolution"] = [actual_size.x, actual_size.y]
	if actual_size != _expected_size:
		_fail(
			(
				"Capture %s is %dx%d; expected %dx%d."
				% [
					checkpoint_name,
					actual_size.x,
					actual_size.y,
					_expected_size.x,
					_expected_size.y
				]
			)
		)
	var projected_target := _capture_camera.unproject_position(target_position)
	record["target_screen_position"] = [projected_target.x, projected_target.y]
	if not _is_target_framed(target_position, actual_size):
		_fail("Capture %s has a target outside the safe camera frame." % checkpoint_name)
	var image_stats := _measure_image(image)
	record["image_stats"] = image_stats
	if float(image_stats.get("luminance_spread", 0.0)) < MIN_LUMINANCE_SPREAD:
		_fail("Capture %s has no meaningful rendered contrast." % checkpoint_name)
	if float(image_stats.get("mean_luminance", 0.0)) < MIN_MEAN_LUMINANCE:
		_fail("Capture %s is too dark to inspect useful geometry." % checkpoint_name)

	var filename := "%s_%s.png" % [checkpoint_name, _run_id]
	var absolute_path := _output_directory.path_join(filename)
	var save_error := image.save_png(absolute_path)
	var png_written := false
	if save_error != OK or not FileAccess.file_exists(absolute_path):
		_fail("Could not save PNG for %s: %s" % [checkpoint_name, error_string(save_error)])
	else:
		var png_bytes := FileAccess.get_file_as_bytes(absolute_path)
		if png_bytes.is_empty():
			_fail("PNG capture for %s was written empty." % checkpoint_name)
		else:
			record["image"] = absolute_path
			record["png_bytes"] = png_bytes.size()
			png_written = true
	record["ok"] = png_written and _failures.size() == failure_count_before
	_checkpoint_records.append(record)


func _is_target_framed(target_position: Vector3, image_size: Vector2i) -> bool:
	if _capture_camera.is_position_behind(target_position):
		return false
	var screen_position := _capture_camera.unproject_position(target_position)
	var margin := Vector2(maxf(18.0, image_size.x * 0.035), maxf(18.0, image_size.y * 0.035))
	return (
		screen_position.x >= margin.x
		and screen_position.y >= margin.y
		and screen_position.x <= image_size.x - margin.x
		and screen_position.y <= image_size.y - margin.y
	)


func _measure_image(image: Image) -> Dictionary:
	var step_x := maxi(1, int(image.get_width() / 32.0))
	var step_y := maxi(1, int(image.get_height() / 24.0))
	var minimum_luminance := 1.0
	var maximum_luminance := 0.0
	var total_luminance := 0.0
	var sample_count := 0
	var near_black_count := 0
	for y in range(0, image.get_height(), step_y):
		for x in range(0, image.get_width(), step_x):
			var pixel := image.get_pixel(x, y)
			var luminance := pixel.r * 0.2126 + pixel.g * 0.7152 + pixel.b * 0.0722
			minimum_luminance = minf(minimum_luminance, luminance)
			maximum_luminance = maxf(maximum_luminance, luminance)
			total_luminance += luminance
			sample_count += 1
			if luminance < 0.015:
				near_black_count += 1
	var mean_luminance := total_luminance / float(maxi(sample_count, 1))
	return {
		"sample_count": sample_count,
		"mean_luminance": mean_luminance,
		"luminance_spread": maximum_luminance - minimum_luminance,
		"near_black_fraction": float(near_black_count) / float(maxi(sample_count, 1)),
	}


func _hit_y(hit: Dictionary) -> float:
	var hit_position: Vector3 = hit.get("position", Vector3.ZERO)
	return hit_position.y


func _ground_hit(world_position: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(
		world_position + Vector3.UP, world_position - Vector3.UP, 1
	)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	return root.get_world_3d().direct_space_state.intersect_ray(query)


func _create_debug_overlay() -> void:
	var canvas := CanvasLayer.new()
	canvas.name = "VisualQaDebugOverlay"
	canvas.layer = 20
	var panel := PanelContainer.new()
	panel.position = Vector2(12.0, 12.0)
	panel.custom_minimum_size = Vector2(480.0, 68.0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.025, 0.035, 0.04, 0.86)
	style.content_margin_left = 12.0
	style.content_margin_top = 8.0
	style.content_margin_right = 12.0
	style.content_margin_bottom = 8.0
	panel.add_theme_stylebox_override("panel", style)
	_overlay_label = Label.new()
	_overlay_label.add_theme_color_override("font_color", Color(0.9, 0.96, 0.91, 1.0))
	_overlay_label.add_theme_font_size_override("font_size", 14)
	panel.add_child(_overlay_label)
	canvas.add_child(panel)
	root.add_child(canvas)


func _overlay_text(checkpoint_name: String, target_position: Vector3) -> String:
	return (
		"VISUAL QA  |  %s\nTarget: %s  ·  Resolution: %dx%d"
		% [
			checkpoint_name,
			str(target_position.snapped(Vector3(0.01, 0.01, 0.01))),
			_expected_size.x,
			_expected_size.y,
		]
	)


func _wait_for_render_frames(frame_count: int) -> void:
	for _frame in range(maxi(frame_count, 1)):
		await process_frame
		await RenderingServer.frame_post_draw


func _hold_movie_frames() -> void:
	var target_frame := _run_started_frame + _movie_frames
	while Engine.get_frames_drawn() < target_frame:
		await process_frame
		await RenderingServer.frame_post_draw


func _remove_workbench() -> void:
	if not _workbench_placed or _voxel_world == null or not is_instance_valid(_voxel_world):
		return
	var result := _voxel_world.try_edit_voxel(_workbench_position, 0)
	if not bool(result.get("ok", false)):
		_fail(
			(
				"Could not roll back the temporary workbench edit: %s"
				% str(result.get("error", "unknown edit error"))
			)
		)
	_workbench_placed = false


func _finish(exit_code: int) -> void:
	if _finished:
		return
	_finished = true
	_remove_workbench()
	if is_instance_valid(_world_scene):
		_world_scene.set("_gameplay_save_enabled", false)
		_world_scene.set("_entity_save_enabled", false)
		var parent := _world_scene.get_parent()
		if parent != null:
			parent.remove_child(_world_scene)
		_world_scene.free()
	_world_scene = null
	_remove_temporary_save_files()
	_write_manifest()
	if _failures.is_empty() and exit_code == 0:
		print(
			(
				"Visual QA passed: %d PNG checkpoints at %dx%d."
				% [
					_checkpoint_records.size(),
					_expected_size.x,
					_expected_size.y,
				]
			)
		)
	else:
		for failure in _failures:
			push_error("Visual QA failure: %s" % failure)
		quit(1)
		return
	quit(exit_code)


func _remove_temporary_save_files() -> void:
	if _temp_save_absolute_directory.is_empty():
		return
	if not DirAccess.dir_exists_absolute(_temp_save_absolute_directory):
		return
	var world_hash := DEMO_WORLD_ID.sha256_text().substr(0, 24)
	var filenames := [
		"world_%s.json" % world_hash,
		"gameplay_%s.json" % world_hash,
		"entities_%s.json" % world_hash,
	]
	for filename in filenames:
		for suffix in ["", ".tmp", ".bak"]:
			var save_path := _temp_save_absolute_directory.path_join(filename + suffix)
			if FileAccess.file_exists(save_path):
				var error := DirAccess.remove_absolute(save_path)
				if error != OK:
					_fail("Could not remove temporary visual QA save file: %s" % save_path)
	var directory := DirAccess.open(_temp_save_absolute_directory)
	if (
		directory != null
		and directory.get_files().is_empty()
		and directory.get_directories().is_empty()
	):
		var remove_error := DirAccess.remove_absolute(_temp_save_absolute_directory)
		if remove_error != OK:
			_fail("Could not remove temporary visual QA save directory.")


func _write_manifest() -> void:
	if _output_directory.is_empty():
		return
	var manifest := {
		"schema_version": 1,
		"run_id": _run_id,
		"engine_version": Engine.get_version_info().get("string", "unknown"),
		"expected_resolution": [_expected_size.x, _expected_size.y],
		"debug_overlays": _debug_overlays,
		"movie_path": _movie_path,
		"movie_frames": _movie_frames,
		"animation_review":
		(
			"The demo resident is a static CapsuleMesh; no humanoid rig or AnimationPlayer "
			+ "exists in this scene."
		),
		"checkpoints": _checkpoint_records,
		"failures": _failures,
	}
	var manifest_path := _output_directory.path_join("visual_qa_%s.json" % _run_id)
	var manifest_file := FileAccess.open(manifest_path, FileAccess.WRITE)
	if manifest_file == null:
		_fail("Could not write visual QA manifest: %s" % error_string(FileAccess.get_open_error()))
		return
	manifest_file.store_string(JSON.stringify(manifest, "\t"))
	manifest_file.close()


func _globalize_path(path: String) -> String:
	if path.is_empty():
		return ""
	if path.begins_with("res://") or path.begins_with("user://"):
		return ProjectSettings.globalize_path(path)
	if path.is_absolute_path():
		return path
	return ProjectSettings.globalize_path("res://").path_join(path)


func _vector3_record(value: Vector3) -> Array[float]:
	return [value.x, value.y, value.z]


func _fail(message: String) -> void:
	_failures.append(message)
