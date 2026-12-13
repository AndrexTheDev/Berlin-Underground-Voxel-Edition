class_name HumanoidRigAuditTest
extends GdUnitTestSuite


func test_bone_map_uses_humanoid_profile_aliases_and_rejects_retarget_aliases() -> void:
	var skeleton := Skeleton3D.new()
	auto_free(skeleton)
	add_child(skeleton)
	_add_humanoid_profile_bones(skeleton)
	skeleton.add_bone("pelvis")

	var result := HumanoidRigAudit.create_humanoid_bone_map(skeleton, {"Hips": "pelvis"})
	var bone_map := result.get("bone_map") as BoneMap
	assert_bool(bool(result.get("ok", false))).is_true()
	assert_bool(bone_map != null).is_true()
	assert_bool(bone_map.profile is SkeletonProfileHumanoid).is_true()
	assert_str(str(bone_map.get_skeleton_bone_name("Hips"))).is_equal("pelvis")
	assert_str(str(bone_map.get_skeleton_bone_name("Spine"))).is_equal("Spine")

	var retarget_result := HumanoidRigAudit.create_retarget_modifier(bone_map)
	assert_bool(bool(retarget_result.get("ok", true))).is_false()
	assert_str(str(retarget_result.get("error", ""))).contains("canonicalize")
	var missing_required: Array = retarget_result.get("missing_required", [])
	assert_int(missing_required.size()).is_equal(0)
	var noncanonical_names: Array = retarget_result.get("noncanonical_names", [])
	assert_int(noncanonical_names.size()).is_equal(1)
	assert_str(str(noncanonical_names[0])).is_equal("Hips -> pelvis")


func test_retarget_modifier_accepts_canonical_profile_bone_names() -> void:
	var skeleton := Skeleton3D.new()
	auto_free(skeleton)
	add_child(skeleton)
	_add_humanoid_profile_bones(skeleton)

	var bone_map_result := HumanoidRigAudit.create_humanoid_bone_map(skeleton)
	assert_bool(bool(bone_map_result.get("ok", false))).is_true()
	var retarget_result := HumanoidRigAudit.create_retarget_modifier(
		bone_map_result.get("bone_map") as BoneMap
	)
	assert_bool(bool(retarget_result.get("ok", false))).is_true()
	var modifier := retarget_result.get("modifier") as RetargetModifier3D
	assert_bool(modifier != null).is_true()
	auto_free(modifier)


func test_bone_map_rejects_mapping_one_skeleton_bone_twice() -> void:
	var skeleton := Skeleton3D.new()
	auto_free(skeleton)
	add_child(skeleton)
	skeleton.add_bone("pelvis")

	var result := HumanoidRigAudit.create_humanoid_bone_map(
		skeleton, {"Hips": "pelvis", "Spine": "pelvis"}
	)
	assert_bool(bool(result.get("ok", true))).is_false()
	assert_str(str(result.get("error", ""))).contains("mapped more than once")


func test_rig_scale_and_non_finite_rest_pose_are_reported_without_silent_fixing() -> void:
	var skeleton := Skeleton3D.new()
	auto_free(skeleton)
	add_child(skeleton)
	skeleton.add_bone("Hips")
	skeleton.scale = Vector3(1.5, 1.0, 1.0)

	var scale_report := HumanoidRigAudit.audit_skeleton(skeleton)
	assert_bool(bool(scale_report.get("ok", false))).is_true()
	var warnings: Array = scale_report.get("warnings", [])
	assert_bool(not warnings.is_empty()).is_true()

	skeleton.set_bone_rest(0, Transform3D(Basis.from_scale(Vector3(-1.0, 1.0, 1.0)), Vector3.ZERO))
	var invalid_rest_report := HumanoidRigAudit.audit_skeleton(skeleton)
	assert_bool(bool(invalid_rest_report.get("ok", true))).is_false()
	var errors: Array = invalid_rest_report.get("errors", [])
	assert_bool(not errors.is_empty()).is_true()


func _add_humanoid_profile_bones(skeleton: Skeleton3D) -> void:
	var profile := SkeletonProfileHumanoid.new()
	for profile_index in range(profile.bone_size):
		var profile_name: StringName = profile.get_bone_name(profile_index)
		if not str(profile_name).is_empty():
			skeleton.add_bone(str(profile_name))
