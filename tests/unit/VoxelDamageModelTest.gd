class_name VoxelDamageModelTest
extends GdUnitTestSuite

const DamageModel = preload("res://src/gameplay/voxel_damage_model.gd")


func test_material_health_and_tool_affinity_are_deterministic() -> void:
	assert_bool(is_equal_approx(DamageModel.health_for_material(5), 1.0)).is_true()
	assert_bool(DamageModel.health_for_material(ItemCatalog.WORKBENCH_MATERIAL_ID) > 0.0).is_true()
	var pickaxe_hit := DamageModel.damage_for_hit(1, "pickaxe")
	var hand_hit := DamageModel.damage_for_hit(1, "hand")
	assert_bool(pickaxe_hit > hand_hit).is_true()
	(
		assert_bool(DamageModel.damage_for_hit(6, "shovel") > DamageModel.damage_for_hit(6, "hand"))
		. is_true()
	)


func test_hits_accumulate_until_the_voxel_breaks() -> void:
	var material_id := 3
	var progress := 0.0
	var first_hit := DamageModel.apply_hit(material_id, progress, "hand")
	assert_bool(bool(first_hit.get("ok", false))).is_true()
	assert_bool(bool(first_hit["broken"])).is_false()
	progress = float(first_hit["total_damage"])
	var second_hit := DamageModel.apply_hit(material_id, progress, "hammer")
	assert_bool(bool(second_hit["broken"])).is_false()
	progress = float(second_hit["total_damage"])
	var final_hit := DamageModel.apply_hit(material_id, progress, "hammer")
	assert_bool(bool(final_hit["broken"])).is_true()
	assert_bool(float(final_hit["remaining_health"]) <= 0.0).is_true()


func test_tool_profiles_include_reach_and_cooldown() -> void:
	var hand := DamageModel.profile("hand")
	var pickaxe := DamageModel.profile("pickaxe")
	assert_bool(float(pickaxe["reach_m"]) > float(hand["reach_m"])).is_true()
	assert_bool(float(pickaxe["cooldown_s"]) > 0.0).is_true()
	assert_bool(bool(DamageModel.apply_hit(0, 0.0, "hand").get("ok", true))).is_false()
