class_name ProjectSetupTest
extends GdUnitTestSuite


func test_compatibility_renderer_is_explicit_for_each_target() -> void:
	var desktop_renderer := str(_setting("rendering/renderer/rendering_method"))
	var mobile_renderer := str(_setting("rendering/renderer/rendering_method.mobile"))
	var web_renderer := str(_setting("rendering/renderer/rendering_method.web"))
	assert_str(desktop_renderer).is_equal("gl_compatibility")
	assert_str(mobile_renderer).is_equal("gl_compatibility")
	assert_str(web_renderer).is_equal("gl_compatibility")


func test_jolt_and_sixty_fps_budgets_are_explicit() -> void:
	assert_str(str(_setting("physics/3d/physics_engine"))).is_equal("Jolt Physics")
	assert_int(int(_setting("application/run/max_fps"))).is_equal(60)
	assert_int(int(_setting("physics/common/physics_ticks_per_second"))).is_equal(60)
	(
		assert_bool(
			bool(_setting("physics/jolt_physics_3d/simulation/use_enhanced_internal_edge_removal"))
		)
		. is_true()
	)
	(
		assert_bool(
			bool(_setting("physics/jolt_physics_3d/queries/use_enhanced_internal_edge_removal"))
		)
		. is_true()
	)
	(
		assert_bool(
			bool(
				_setting(
					"physics/jolt_physics_3d/motion_queries/use_enhanced_internal_edge_removal"
				)
			)
		)
		. is_true()
	)


func test_texture_import_does_not_require_a_gpu() -> void:
	assert_bool(bool(_setting("rendering/textures/vram_compression/compress_with_gpu"))).is_false()
	var gpu_cache_enabled := bool(
		_setting("rendering/textures/vram_compression/cache_gpu_compressor")
	)
	assert_bool(gpu_cache_enabled).is_false()
	assert_bool(bool(_setting("rendering/textures/vram_compression/import_etc2_astc"))).is_true()
	assert_bool(bool(_setting("rendering/textures/vram_compression/import_s3tc_bptc"))).is_true()


func test_shadow_and_visibility_budgets_are_configured() -> void:
	assert_int(_setting("rendering/lights_and_shadows/directional_shadow/size")).is_equal(512)
	assert_int(_setting("rendering/lights_and_shadows/positional_shadow/atlas_size")).is_equal(512)
	assert_int(_setting("rendering/anti_aliasing/quality/msaa_3d")).is_equal(0)
	assert_bool(bool(_setting("rendering/occlusion_culling/use_occlusion_culling"))).is_true()


func test_main_menu_and_playable_world_scenes_exist() -> void:
	var main_scene_path := str(_setting("application/run/main_scene"))
	assert_bool(ResourceLoader.exists(main_scene_path, "PackedScene")).is_true()
	assert_bool(ResourceLoader.exists("res://scenes/world.tscn", "PackedScene")).is_true()
	assert_bool(ResourceLoader.exists("res://scenes/player.tscn", "PackedScene")).is_true()

	var menu_scene := load(main_scene_path) as PackedScene
	var menu_root := menu_scene.instantiate() as Control
	assert_bool(menu_root.find_child("StartButton", true, false) is Button).is_true()
	assert_bool(menu_root.find_child("OpenWorldButton", true, false) is Button).is_true()
	assert_bool(menu_root.find_child("QuitButton", true, false) is Button).is_true()
	menu_root.free()


func test_world_scene_has_one_orthogonal_directional_light() -> void:
	var packed_scene := load("res://scenes/world.tscn") as PackedScene
	var root := auto_free(packed_scene.instantiate()) as Node3D
	var directional_lights := root.find_children("*", "DirectionalLight3D", true, false)
	assert_int(directional_lights.size()).is_equal(1)
	var sun := directional_lights[0] as DirectionalLight3D
	assert_int(sun.directional_shadow_mode).is_equal(0)
	assert_bool(root.find_child("VoxelWorld", true, false) is Node3D).is_true()
	assert_bool(root.find_child("Player", true, false) is CharacterBody3D).is_true()
	root.free()


func _setting(setting_path: String) -> Variant:
	return ProjectSettings.get_setting(setting_path)
