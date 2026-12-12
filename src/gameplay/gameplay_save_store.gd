class_name GameplaySaveStore
extends RefCounted

## Separate, bounded save for player inventory and logical time; voxel edits keep their M1 store.
const InventoryScript = preload("res://src/gameplay/inventory_state.gd")
const SCHEMA_VERSION := 1
const MAX_SAVE_BYTES := 128 * 1024
const MAX_GAME_TIME_SECONDS := 1.0e12
const DEFAULT_GAME_TIME_SECONDS := 400.0
const DEFAULT_TIME_SCALE_INDEX := 2
const MAX_WORLD_ID_LENGTH := 1024


static func load_state(path: String, world_id: String) -> Dictionary:
	if not _valid_identity(path, world_id):
		return _failure("gameplay save path or world identity is invalid")
	if not FileAccess.file_exists(path):
		var backup_path := path + ".bak"
		if FileAccess.file_exists(backup_path):
			var recover_error := DirAccess.rename_absolute(
				ProjectSettings.globalize_path(backup_path), ProjectSettings.globalize_path(path)
			)
			if recover_error != OK:
				return _failure("could not recover the previous gameplay save")
		else:
			return {
				"ok": true,
				"found": false,
				"inventory": [],
				"game_time_seconds": DEFAULT_GAME_TIME_SECONDS,
				"time_scale_index": DEFAULT_TIME_SCALE_INDEX,
				"migrated": false,
			}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _failure("could not open gameplay save")
	if file.get_length() <= 0 or file.get_length() > MAX_SAVE_BYTES:
		return _failure("gameplay save size is outside the safe range")
	var parser := JSON.new()
	var parse_error := parser.parse(file.get_as_text())
	if parse_error != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return _failure("gameplay save contains invalid JSON")
	var payload: Dictionary = parser.data
	var saved_world_id: Variant = payload.get("world_id")
	if typeof(saved_world_id) != TYPE_STRING:
		return _failure("gameplay save world identity is missing or invalid")
	if str(saved_world_id) != world_id:
		return _failure("gameplay save belongs to a different world")
	var version_value: Variant = payload.get("schema_version")
	if not _is_integer(version_value):
		return _failure("gameplay save version is missing or invalid")
	var version := int(version_value)
	if version == 0:
		return _migrate_v0(payload)
	if version != SCHEMA_VERSION:
		return _failure("unsupported gameplay save version")
	return _validate_v1_payload(payload)


static func save_state(
	path: String,
	world_id: String,
	inventory_slots: Variant,
	game_time_seconds: float,
	time_scale_index: int
) -> Dictionary:
	if not _valid_identity(path, world_id):
		return _failure("gameplay save path or world identity is invalid")
	var inventory_validation := InventoryScript.validate_serialized_slots(inventory_slots)
	if not bool(inventory_validation.get("ok", false)):
		return _failure("gameplay inventory is invalid: %s" % inventory_validation.get("error", ""))
	if not _valid_clock(game_time_seconds, time_scale_index):
		return _failure("gameplay clock state is invalid")
	var payload := {
		"schema_version": SCHEMA_VERSION,
		"world_id": world_id,
		"inventory": inventory_validation["slots"],
		"game_time_seconds": game_time_seconds,
		"time_scale_index": time_scale_index,
	}
	var serialized := JSON.stringify(payload)
	if serialized.to_utf8_buffer().size() > MAX_SAVE_BYTES:
		return _failure("serialized gameplay save exceeds the safe size limit")
	return _write_atomically(path, serialized)


static func _validate_v1_payload(payload: Dictionary) -> Dictionary:
	var inventory_value: Variant = payload.get("inventory")
	var inventory_validation := InventoryScript.validate_serialized_slots(inventory_value)
	if not bool(inventory_validation.get("ok", false)):
		return _failure(
			"gameplay save inventory is invalid: %s" % inventory_validation.get("error", "")
		)
	var time_value: Variant = payload.get("game_time_seconds")
	var scale_value: Variant = payload.get("time_scale_index")
	if not _is_number(time_value) or not _is_integer(scale_value):
		return _failure("gameplay save clock state is missing or invalid")
	var game_time_seconds := float(time_value)
	var time_scale_index := int(scale_value)
	if not _valid_clock(game_time_seconds, time_scale_index):
		return _failure("gameplay save clock state is outside the safe range")
	return {
		"ok": true,
		"found": true,
		"inventory": inventory_validation["slots"],
		"game_time_seconds": game_time_seconds,
		"time_scale_index": time_scale_index,
		"migrated": false,
	}


static func _migrate_v0(payload: Dictionary) -> Dictionary:
	var old_items: Variant = payload.get("items", {})
	if typeof(old_items) != TYPE_DICTIONARY:
		return _failure("legacy gameplay save has no item-count map")
	var inventory = InventoryScript.new()
	for item_id_value in old_items:
		if typeof(item_id_value) != TYPE_STRING or not _is_integer(old_items[item_id_value]):
			return _failure("legacy gameplay save contains an invalid item count")
		var item_id := str(item_id_value)
		var amount := int(old_items[item_id_value])
		if amount <= 0 or amount > 100000:
			return _failure("legacy gameplay save contains an out-of-range item count")
		var add_result: Dictionary = inventory.add_item(item_id, amount)
		if not bool(add_result.get("ok", false)):
			return _failure("legacy gameplay inventory does not fit the current limits")
	var time_value: Variant = payload.get("game_time_seconds", DEFAULT_GAME_TIME_SECONDS)
	var scale_value: Variant = payload.get("time_scale_index", DEFAULT_TIME_SCALE_INDEX)
	if not _is_number(time_value) or not _is_integer(scale_value):
		return _failure("legacy gameplay save clock state is invalid")
	var game_time_seconds := float(time_value)
	var time_scale_index := int(scale_value)
	if not _valid_clock(game_time_seconds, time_scale_index):
		return _failure("legacy gameplay save clock state is outside the safe range")
	return {
		"ok": true,
		"found": true,
		"inventory": inventory.serialize(),
		"game_time_seconds": game_time_seconds,
		"time_scale_index": time_scale_index,
		"migrated": true,
	}


static func _write_atomically(path: String, serialized: String) -> Dictionary:
	var directory_path := path.get_base_dir()
	var directory_error := DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(directory_path)
	)
	if directory_error != OK and directory_error != ERR_ALREADY_EXISTS:
		return _failure("could not create the gameplay save directory")
	var temporary_path := path + ".tmp"
	var backup_path := path + ".bak"
	var temporary_file := FileAccess.open(temporary_path, FileAccess.WRITE)
	if temporary_file == null:
		return _failure("could not create a temporary gameplay save")
	temporary_file.store_string(serialized)
	temporary_file.flush()
	var write_error := temporary_file.get_error()
	temporary_file.close()
	if write_error != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temporary_path))
		return _failure("could not write the temporary gameplay save")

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
			return _failure("could not preserve the previous gameplay save")
	var replace_error := DirAccess.rename_absolute(temporary_absolute, destination_absolute)
	if replace_error != OK:
		if has_existing_save:
			DirAccess.rename_absolute(backup_absolute, destination_absolute)
		DirAccess.remove_absolute(temporary_absolute)
		return _failure("could not replace the gameplay save")
	if has_existing_save and FileAccess.file_exists(backup_path):
		DirAccess.remove_absolute(backup_absolute)
	return {"ok": true}


static func _valid_identity(path: String, world_id: String) -> bool:
	return (
		path.begins_with("user://")
		and not world_id.is_empty()
		and world_id.length() <= MAX_WORLD_ID_LENGTH
	)


static func _valid_clock(game_time_seconds: float, time_scale_index: int) -> bool:
	return (
		is_finite(game_time_seconds)
		and game_time_seconds >= 0.0
		and game_time_seconds <= MAX_GAME_TIME_SECONDS
		and time_scale_index >= 0
		and time_scale_index < WorldClock.TIME_SCALES.size()
	)


static func _is_integer(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) != TYPE_FLOAT:
		return false
	var number := float(value)
	return is_finite(number) and absf(number) <= 9007199254740991.0 and number == floor(number)


static func _is_number(value: Variant) -> bool:
	return (typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT) and is_finite(float(value))


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
