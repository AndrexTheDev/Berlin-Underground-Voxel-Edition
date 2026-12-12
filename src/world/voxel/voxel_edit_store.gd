class_name VoxelEditStore
extends RefCounted

## Versioned, bounded save format for per-voxel player edits.
const SCHEMA_VERSION := 1
const MAX_EDITS := 200000
const MAX_SAVE_BYTES := 16 * 1024 * 1024
const MAX_ABSOLUTE_Y := 2147483647
const MIN_ABSOLUTE_Y := -2147483648


static func load_edits(path: String, world_id: String, region_size: int) -> Dictionary:
	if not path.begins_with("user://"):
		return _failure("save path must be inside user://")
	if region_size < 1 or region_size > 65535:
		return _failure("region size is invalid")
	if not FileAccess.file_exists(path):
		var backup_path := path + ".bak"
		if FileAccess.file_exists(backup_path):
			var recover_error := DirAccess.rename_absolute(
				ProjectSettings.globalize_path(backup_path), ProjectSettings.globalize_path(path)
			)
			if recover_error != OK:
				return _failure("could not recover the previous world save")
		else:
			return {"ok": true, "edits": []}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _failure("could not open world save")
	if file.get_length() <= 0 or file.get_length() > MAX_SAVE_BYTES:
		return _failure("world save size is outside the safe range")
	var parser := JSON.new()
	var parse_error := parser.parse(file.get_as_text())
	if parse_error != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return _failure("world save contains invalid JSON")
	var payload: Dictionary = parser.data
	if int(payload.get("schema_version", -1)) != SCHEMA_VERSION:
		return _failure("unsupported world save version")
	if str(payload.get("world_id", "")) != world_id:
		return _failure("world save belongs to a different world")
	var source_edits: Variant = payload.get("edits", [])
	if typeof(source_edits) != TYPE_ARRAY or source_edits.size() > MAX_EDITS:
		return _failure("world save edits are missing or exceed the safe limit")
	var edits: Array[Dictionary] = []
	var seen: Dictionary = {}
	for source_value in source_edits:
		var validated := _validate_edit(source_value, region_size)
		if not bool(validated.get("ok", false)):
			return validated
		var edit: Dictionary = validated["edit"]
		var key := _edit_key(edit)
		if seen.has(key):
			return _failure("world save contains duplicate voxel edits")
		seen[key] = true
		edits.append(edit)
	return {"ok": true, "edits": edits}


static func save_edits(
	path: String, world_id: String, region_size: int, edits: Array
) -> Dictionary:
	if not path.begins_with("user://"):
		return _failure("save path must be inside user://")
	if world_id.is_empty() or region_size < 1 or region_size > 65535:
		return _failure("world save identity or region size is invalid")
	if edits.size() > MAX_EDITS:
		return _failure("world save exceeds the safe edit limit")
	var normalized_edits: Array[Dictionary] = []
	var seen: Dictionary = {}
	for source_value in edits:
		var validated := _validate_edit(source_value, region_size)
		if not bool(validated.get("ok", false)):
			return validated
		var edit: Dictionary = validated["edit"]
		var key := _edit_key(edit)
		if seen.has(key):
			return _failure("world save contains duplicate voxel edits")
		seen[key] = true
		normalized_edits.append(edit)
	var payload := {
		"schema_version": SCHEMA_VERSION,
		"world_id": world_id,
		"edits": normalized_edits,
	}
	var serialized := JSON.stringify(payload)
	if serialized.to_utf8_buffer().size() > MAX_SAVE_BYTES:
		return _failure("serialized world save exceeds the safe size limit")
	var directory_path := path.get_base_dir()
	var directory_error := DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(directory_path)
	)
	if directory_error != OK and directory_error != ERR_ALREADY_EXISTS:
		return _failure("could not create the world save directory")

	var temporary_path := path + ".tmp"
	var backup_path := path + ".bak"
	var temporary_file := FileAccess.open(temporary_path, FileAccess.WRITE)
	if temporary_file == null:
		return _failure("could not create a temporary world save")
	temporary_file.store_string(serialized)
	temporary_file.flush()
	var write_error := temporary_file.get_error()
	temporary_file.close()
	if write_error != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temporary_path))
		return _failure("could not write the temporary world save")

	var destination_absolute := ProjectSettings.globalize_path(path)
	var temporary_absolute := ProjectSettings.globalize_path(temporary_path)
	var backup_absolute := ProjectSettings.globalize_path(backup_path)
	if FileAccess.file_exists(backup_path):
		DirAccess.remove_absolute(backup_absolute)
	var has_existing_save := FileAccess.file_exists(path)
	if has_existing_save:
		var backup_error := DirAccess.rename_absolute(destination_absolute, backup_absolute)
		if backup_error != OK:
			DirAccess.remove_absolute(temporary_absolute)
			return _failure("could not preserve the previous world save")
	var replace_error := DirAccess.rename_absolute(temporary_absolute, destination_absolute)
	if replace_error != OK:
		if has_existing_save:
			DirAccess.rename_absolute(backup_absolute, destination_absolute)
		DirAccess.remove_absolute(temporary_absolute)
		return _failure("could not replace the world save")
	if has_existing_save and FileAccess.file_exists(backup_path):
		DirAccess.remove_absolute(backup_absolute)
	return {"ok": true, "edit_count": normalized_edits.size()}


static func _validate_edit(source_value: Variant, region_size: int) -> Dictionary:
	if typeof(source_value) != TYPE_DICTIONARY:
		return _failure("world save contains a malformed edit")
	var source: Dictionary = source_value
	var field_names := ["region_x", "region_z", "x", "y", "z", "material_id"]
	for field_name in field_names:
		if not _is_integer(source.get(field_name)):
			return _failure("world save edit is missing an integer field")
	var region_x := int(source["region_x"])
	var region_z := int(source["region_z"])
	if (
		region_x < -2147483648
		or region_x > 2147483647
		or region_z < -2147483648
		or region_z > 2147483647
	):
		return _failure("world save edit has out-of-range region coordinates")
	var local_x := int(source["x"])
	var absolute_y := int(source["y"])
	var local_z := int(source["z"])
	var material_id := int(source["material_id"])
	if local_x < 0 or local_x >= region_size or local_z < 0 or local_z >= region_size:
		return _failure("world save edit has out-of-range horizontal coordinates")
	if absolute_y < MIN_ABSOLUTE_Y or absolute_y > MAX_ABSOLUTE_Y:
		return _failure("world save edit has an out-of-range vertical coordinate")
	if material_id < 0 or material_id > VoxelRegionData.MAX_MATERIAL_ID:
		return _failure("world save edit has an unknown material id")
	return {
		"ok": true,
		"edit":
		{
			"region_x": region_x,
			"region_z": region_z,
			"x": local_x,
			"y": absolute_y,
			"z": local_z,
			"material_id": material_id,
		},
	}


static func _edit_key(edit: Dictionary) -> String:
	return "%d,%d,%d,%d,%d" % [edit["region_x"], edit["region_z"], edit["x"], edit["y"], edit["z"]]


static func _is_integer(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) != TYPE_FLOAT:
		return false
	var number := float(value)
	return is_finite(number) and absf(number) <= 9007199254740991.0 and number == floor(number)


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
