@tool
extends EditorScenePostImport

const RigAudit = preload("res://src/animation/humanoid_rig_audit.gd")


func _post_import(scene: Node) -> Object:
	var skeletons: Array[Skeleton3D] = []
	if scene is Skeleton3D:
		skeletons.append(scene as Skeleton3D)
	for node in scene.find_children("*", "Skeleton3D", true, false):
		skeletons.append(node as Skeleton3D)
	for skeleton in skeletons:
		var report: Dictionary = RigAudit.audit_skeleton(skeleton)
		if not bool(report.get("ok", false)):
			push_warning(
				"Rig import audit failed for %s: %s" % [skeleton.name, report.get("errors", [])]
			)
		if not report.get("warnings", []).is_empty():
			push_warning(
				"Rig import audit warnings for %s: %s" % [skeleton.name, report.get("warnings", [])]
			)
		# Reset transient pose overrides only. Imported rest transforms and source files stay intact.
		skeleton.reset_bone_poses()
	return scene
