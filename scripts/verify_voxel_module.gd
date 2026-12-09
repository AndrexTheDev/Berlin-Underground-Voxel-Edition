extends SceneTree


func _initialize() -> void:
	if not ClassDB.class_exists("VoxelTerrain"):
		push_error("Voxel Tools custom module is missing: expected the VoxelTerrain class.")
		quit(1)
		return

	print("Voxel Tools custom module is registered (VoxelTerrain).")
	quit(0)
