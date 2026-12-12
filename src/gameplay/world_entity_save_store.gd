class_name WorldEntitySaveStore
extends RefCounted

## Versioned, bounded persistence for stable NPC/vehicle identities in one world.
const SCHEMA_VERSION := 1
const MAX_SAVE_BYTES := 128 * 1024
const MAX_ENTITIES := 256
const MAX_ENTITY_STATE_BYTES := 4096
const MAX_WORLD_ID_LENGTH := 1024


static func load_state(path: String, world_id: String) -> Dictionary:
	if not _valid_identity(path, world_id):
		return _failure("entity save path or world identity is invalid")
	if not FileAccess.file_exists(path):
		var backup_path := path + ".bak"
		if FileAccess.file_exists(backup_path):
			var recover_error := DirAccess.rename_absolute(
				ProjectSettings.globalize_path(backup_path), ProjectSettings.globalize_path(path)
			)
			if recover_error != OK:
				return _failure("could not recover the previous entity save")
		else:
			return {"ok": true, "found": false, "entities": []}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _failure("could not open entity save")
	if file.get_length() <= 0 or file.get_length() > MAX_SAVE_BYTES:
		return _failure("entity save size is outside the safe range")
	var parser := JSON.new()
	var parse_error := parser.parse(file.get_as_text())
	if parse_error != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return _failure("entity save contains invalid JSON")
	var payload: Dictionary = parser.data
	if typeof(payload.get("world_id")) != TYPE_STRING or str(payload["world_id"]) != world_id:
		return _failure("entity save belongs to a different world")
	var version: Variant = payload.get("schema_version")
	if not _is_integer(version) or int(version) != SCHEMA_VERSION:
		return _failure("entity save version is missing or unsupported")
	var validated := _validate_entities(payload.get("entities"))
	if not bool(validated.get("ok", false)):
		return validated
	return {"ok": true, "found": true, "entities": validated["entities"]}


static func save_state(path: String, world_id: String, entities: Variant) -> Dictionary:
	if not _valid_identity(path, world_id):
		return _failure("entity save path or world identity is invalid")
	var validated := _validate_entities(entities)
	if not bool(validated.get("ok", false)):
		return validated
	var serialized := JSON.stringify(
		{"schema_version": SCHEMA_VERSION, "world_id": world_id, "entities": validated["entities"]}
	)
	if serialized.to_utf8_buffer().size() > MAX_SAVE_BYTES:
		return _failure("serialized entity save exceeds the safe size limit")
	var write_result := _write_atomically(path, serialized)
	if not bool(write_result.get("ok", false)):
		return write_result
	return {"ok": true, "entity_count": validated["entities"].size()}


static func _validate_entities(source_value: Variant) -> Dictionary:
	if typeof(source_value) != TYPE_ARRAY or source_value.size() > MAX_ENTITIES:
		return _failure("entity save must contain at most %d entities" % MAX_ENTITIES)
	var normalized: Array[Dictionary] = []
	var seen_ids: Dictionary = {}
	for entity_value in source_value:
		if typeof(entity_value) != TYPE_DICTIONARY:
			return _failure("entity save contains a malformed entry")
		var entity: Dictionary = entity_value
		var entity_id: Variant = entity.get("entity_id")
		var kind: Variant = entity.get("kind")
		var state: Variant = entity.get("state")
		if (
			typeof(entity_id) != TYPE_STRING
			or not _is_valid_identifier(str(entity_id))
			or typeof(kind) != TYPE_STRING
			or not _is_valid_identifier(str(kind))
			or typeof(state) != TYPE_DICTIONARY
		):
			return _failure("entity save entry has invalid identity, kind, or state")
		if seen_ids.has(str(entity_id)):
			return _failure("entity save contains duplicate stable identities")
		var state_dictionary: Dictionary = state
		if JSON.stringify(state_dictionary).to_utf8_buffer().size() > MAX_ENTITY_STATE_BYTES:
			return _failure("entity save state exceeds its per-entity size limit")
		seen_ids[str(entity_id)] = true
		normalized.append(
			{
				"entity_id": str(entity_id),
				"kind": str(kind),
				"state": state_dictionary.duplicate(true)
			}
		)
	return {"ok": true, "entities": normalized}


static func _write_atomically(path: String, serialized: String) -> Dictionary:
	var directory_error := DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(path.get_base_dir())
	)
	if directory_error != OK and directory_error != ERR_ALREADY_EXISTS:
		return _failure("could not create the entity save directory")
	var temporary_path := path + ".tmp"
	var backup_path := path + ".bak"
	var temporary_file := FileAccess.open(temporary_path, FileAccess.WRITE)
	if temporary_file == null:
		return _failure("could not create a temporary entity save")
	temporary_file.store_string(serialized)
	temporary_file.flush()
	var write_error := temporary_file.get_error()
	temporary_file.close()
	if write_error != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temporary_path))
		return _failure("could not write the temporary entity save")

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
			return _failure("could not preserve the previous entity save")
	var replace_error := DirAccess.rename_absolute(temporary_absolute, destination_absolute)
	if replace_error != OK:
		if has_existing_save:
			DirAccess.rename_absolute(backup_absolute, destination_absolute)
		DirAccess.remove_absolute(temporary_absolute)
		return _failure("could not replace the entity save")
	if has_existing_save and FileAccess.file_exists(backup_path):
		DirAccess.remove_absolute(backup_absolute)
	return {"ok": true}


static func _valid_identity(path: String, world_id: String) -> bool:
	return (
		path.begins_with("user://")
		and not world_id.is_empty()
		and world_id.length() <= MAX_WORLD_ID_LENGTH
	)


static func _is_valid_identifier(value: String) -> bool:
	if value.is_empty() or value.length() > 128 or value != value.strip_edges():
		return false
	for character in value:
		var codepoint := character.unicode_at(0)
		var is_digit := codepoint >= 48 and codepoint <= 57
		var is_uppercase := codepoint >= 65 and codepoint <= 90
		var is_lowercase := codepoint >= 97 and codepoint <= 122
		if not (is_digit or is_uppercase or is_lowercase or codepoint in [45, 46, 58, 95]):
			return false
	return true


static func _is_integer(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) != TYPE_FLOAT:
		return false
	var number := float(value)
	return is_finite(number) and absf(number) <= 9007199254740991.0 and number == floor(number)


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
