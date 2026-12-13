class_name HumanoidRigAudit
extends RefCounted

const SCALE_TOLERANCE := 0.001
const POSE_TOLERANCE := 0.001


static func create_humanoid_bone_map(skeleton: Skeleton3D, aliases: Dictionary = {}) -> Dictionary:
	if skeleton == null or not is_instance_valid(skeleton):
		return {"ok": false, "error": "a live Skeleton3D is required"}
	var profile := SkeletonProfileHumanoid.new()
	var bone_map := BoneMap.new()
	bone_map.profile = profile
	var missing_required: Array[String] = []
	var used_skeleton_names: Dictionary = {}
	var mapped_count := 0

	for profile_index in range(profile.bone_size):
		var profile_name: StringName = profile.get_bone_name(profile_index)
		if str(profile_name).is_empty():
			continue
		var alias_value: Variant = aliases.get(
			profile_name, aliases.get(str(profile_name), profile_name)
		)
		if typeof(alias_value) != TYPE_STRING and typeof(alias_value) != TYPE_STRING_NAME:
			return {
				"ok": false,
				"error": "alias for %s must be a bone name" % str(profile_name),
			}
		var skeleton_name := StringName(str(alias_value))
		if str(skeleton_name).is_empty():
			if profile.is_required(profile_index):
				missing_required.append(str(profile_name))
			continue
		if skeleton.find_bone(str(skeleton_name)) < 0:
			if profile.is_required(profile_index):
				missing_required.append(str(profile_name))
			continue
		if used_skeleton_names.has(skeleton_name):
			return {
				"ok": false,
				"error": "skeleton bone %s is mapped more than once" % str(skeleton_name),
			}
		bone_map.set_skeleton_bone_name(profile_name, skeleton_name)
		used_skeleton_names[skeleton_name] = true
		mapped_count += 1

	var audit := audit_skeleton(skeleton)
	return {
		"ok": missing_required.is_empty() and bool(audit.get("ok", false)),
		"bone_map": bone_map,
		"profile": profile,
		"mapped_count": mapped_count,
		"missing_required": missing_required,
		"audit": audit,
	}


static func create_retarget_modifier(bone_map: BoneMap) -> Dictionary:
	if bone_map == null or not is_instance_valid(bone_map):
		return {"ok": false, "error": "a configured BoneMap is required"}
	if not (bone_map.profile is SkeletonProfileHumanoid):
		return {"ok": false, "error": "the BoneMap must use SkeletonProfileHumanoid"}
	var profile := bone_map.profile as SkeletonProfileHumanoid
	var missing_required: Array[String] = []
	var noncanonical_names: Array[String] = []
	for profile_index in range(profile.bone_size):
		var profile_name: StringName = profile.get_bone_name(profile_index)
		if str(profile_name).is_empty():
			continue
		var skeleton_name := bone_map.get_skeleton_bone_name(profile_name)
		if str(skeleton_name).is_empty():
			if profile.is_required(profile_index):
				missing_required.append(str(profile_name))
		elif skeleton_name != profile_name:
			noncanonical_names.append("%s -> %s" % [str(profile_name), str(skeleton_name)])
	if not missing_required.is_empty() or not noncanonical_names.is_empty():
		return {
			"ok": false,
			"error":
			(
				"RetargetModifier3D resolves profile bone names exactly; "
				+ "canonicalize mapped bones before attaching it"
			),
			"missing_required": missing_required,
			"noncanonical_names": noncanonical_names,
		}
	var modifier := RetargetModifier3D.new()
	modifier.profile = profile
	return {"ok": true, "modifier": modifier}


static func audit_skeleton(skeleton: Skeleton3D) -> Dictionary:
	if skeleton == null or not is_instance_valid(skeleton):
		return {"ok": false, "errors": ["a live Skeleton3D is required"], "warnings": []}
	var errors: Array[String] = []
	var warnings: Array[String] = []
	var root_scale := skeleton.scale
	if (
		not _is_finite_vector(root_scale)
		or minf(root_scale.x, minf(root_scale.y, root_scale.z)) <= 0.0
	):
		errors.append("skeleton root scale is non-finite, zero, or negative")
	elif not _is_unit_scale(root_scale):
		warnings.append("skeleton root scale is %s, not unit scale" % str(root_scale))

	for bone_index in range(skeleton.get_bone_count()):
		var bone_name := skeleton.get_bone_name(bone_index)
		var rest := skeleton.get_bone_rest(bone_index)
		if not _is_finite_transform(rest):
			errors.append("bone %s has a non-finite rest transform" % bone_name)
			continue
		var rest_scale := rest.basis.get_scale()
		if (
			minf(rest_scale.x, minf(rest_scale.y, rest_scale.z)) <= 0.0
			or rest.basis.determinant() <= 0.0
		):
			errors.append("bone %s has zero, negative, or mirrored rest scale" % bone_name)
		elif not _is_unit_scale(rest_scale):
			warnings.append("bone %s has non-unit rest scale %s" % [bone_name, rest_scale])

		var pose := skeleton.get_bone_pose(bone_index)
		if not _is_finite_transform(pose):
			errors.append("bone %s has a non-finite imported pose" % bone_name)
			continue
		var pose_scale := skeleton.get_bone_pose_scale(bone_index)
		if (
			minf(pose_scale.x, minf(pose_scale.y, pose_scale.z)) <= 0.0
			or pose.basis.determinant() <= 0.0
		):
			errors.append("bone %s has zero, negative, or mirrored pose scale" % bone_name)
		elif not _is_unit_scale(pose_scale):
			warnings.append("bone %s has a non-unit pose scale %s" % [bone_name, pose_scale])
		if pose.origin.length() > POSE_TOLERANCE or not pose.basis.is_equal_approx(Basis.IDENTITY):
			warnings.append("bone %s has a pose override relative to rest" % bone_name)

	return {
		"ok": errors.is_empty(),
		"bone_count": skeleton.get_bone_count(),
		"errors": errors,
		"warnings": warnings
	}


static func _is_unit_scale(value: Vector3) -> bool:
	return (
		absf(value.x - 1.0) <= SCALE_TOLERANCE
		and absf(value.y - 1.0) <= SCALE_TOLERANCE
		and absf(value.z - 1.0) <= SCALE_TOLERANCE
	)


static func _is_finite_vector(value: Vector3) -> bool:
	return is_finite(value.x) and is_finite(value.y) and is_finite(value.z)


static func _is_finite_transform(value: Transform3D) -> bool:
	return (
		_is_finite_vector(value.origin)
		and _is_finite_vector(value.basis.x)
		and _is_finite_vector(value.basis.y)
		and _is_finite_vector(value.basis.z)
	)
