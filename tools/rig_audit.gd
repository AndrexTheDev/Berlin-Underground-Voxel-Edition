extends SceneTree

const RigAudit = preload("res://src/animation/humanoid_rig_audit.gd")

var _exit_code := 0
var _audited_rig_count := 0
var _scene_count := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var paths := OS.get_cmdline_user_args()
	if paths.is_empty():
		paths = _collect_asset_scenes("res://assets")
	if paths.is_empty():
		print("Rig audit: no GLTF or scene assets were found under res://assets.")
		quit(0)
		return
	for path in paths:
		await _audit_scene(path)
	print("Rig audit complete: %d rig(s) across %d scene(s)." % [_audited_rig_count, _scene_count])
	quit(_exit_code)


func _audit_scene(path: String) -> void:
	var packed_scene := ResourceLoader.load(path) as PackedScene
	if packed_scene == null:
		_fail("Could not load asset as a PackedScene: %s" % path)
		return
	var scene := packed_scene.instantiate()
	if scene == null:
		_fail("Could not instantiate rig asset: %s" % path)
		return
	root.add_child(scene)
	await process_frame
	_scene_count += 1
	var skeletons: Array[Skeleton3D] = []
	if scene is Skeleton3D:
		skeletons.append(scene as Skeleton3D)
	for node in scene.find_children("*", "Skeleton3D", true, false):
		skeletons.append(node as Skeleton3D)
	if skeletons.is_empty():
		print("Rig audit: %s contains no Skeleton3D." % path)
	else:
		for skeleton in skeletons:
			_audited_rig_count += 1
			var report: Dictionary = RigAudit.audit_skeleton(skeleton)
			if not bool(report.get("ok", false)):
				_fail("%s/%s: %s" % [path, skeleton.name, report.get("errors", [])])
			else:
				print(
					(
						"Rig audit: %s/%s has %d bone(s); warnings=%s"
						% [
							path,
							skeleton.name,
							report.get("bone_count", 0),
							report.get("warnings", [])
						]
					)
				)
	scene.queue_free()
	await process_frame


func _collect_asset_scenes(directory_path: String) -> PackedStringArray:
	var paths := PackedStringArray()
	var directory := DirAccess.open(directory_path)
	if directory == null:
		_fail("Could not open asset directory: %s" % directory_path)
		return paths
	directory.list_dir_begin()
	var entry := directory.get_next()
	while not entry.is_empty():
		if entry in [".", ".."] or entry.begins_with("."):
			entry = directory.get_next()
			continue
		var candidate_path := directory_path.path_join(entry)
		if directory.current_is_dir():
			paths.append_array(_collect_asset_scenes(candidate_path))
		elif entry.get_extension().to_lower() in ["glb", "gltf", "tscn"]:
			paths.append(candidate_path)
		entry = directory.get_next()
	directory.list_dir_end()
	paths.sort()
	return paths


func _fail(message: String) -> void:
	_exit_code = 1
	push_error("Rig audit: %s" % message)
