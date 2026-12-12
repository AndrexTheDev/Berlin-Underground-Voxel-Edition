class_name EntityRegistry
extends Node

signal entity_registered(entity_id: String, entity: Node3D, kind: String, owner_id: String)
signal entity_unregistered(entity_id: String)

const MAX_ENTITIES := 256
const MAX_IDENTIFIER_LENGTH := 128
const ENTITY_ID_META := &"world_entity_id"
const ENTITY_KIND_META := &"world_entity_kind"
const ENTITY_OWNER_META := &"world_entity_owner"

var _entries: Dictionary = {}


# gdlint: disable=max-returns
func register_entity(
	entity_id: String, entity: Node3D, kind: String, owner_id: String = ""
) -> Dictionary:
	_prune_invalid_entities()
	if not _is_valid_identifier(entity_id) or not _is_valid_identifier(kind):
		return _failure("entity identity or kind is invalid")
	if not owner_id.is_empty() and not _is_valid_identifier(owner_id):
		return _failure("entity owner identity is invalid")
	if not is_instance_valid(entity) or entity.is_queued_for_deletion():
		return _failure("entity node is not available")
	if _entries.has(entity_id):
		return _failure("entity identity is already registered")
	if entity.has_meta(ENTITY_ID_META) and str(entity.get_meta(ENTITY_ID_META)) != entity_id:
		return _failure("entity node already has a different stable identity")
	if _entries.size() >= MAX_ENTITIES:
		return _failure("entity registry reached its bounded capacity")

	var tree_exiting_callback := Callable(self, "_on_entity_tree_exiting").bind(entity_id)
	_entries[entity_id] = {
		"reference": weakref(entity),
		"kind": kind,
		"owner_id": owner_id,
		"tree_exiting_callback": tree_exiting_callback,
	}
	entity.set_meta(ENTITY_ID_META, entity_id)
	entity.set_meta(ENTITY_KIND_META, kind)
	entity.set_meta(ENTITY_OWNER_META, owner_id)
	entity.tree_exiting.connect(tree_exiting_callback, CONNECT_ONE_SHOT)
	entity_registered.emit(entity_id, entity, kind, owner_id)
	return {"ok": true}


func resolve_entity(entity_id: String) -> Node3D:
	if not _entries.has(entity_id):
		return null
	var entry: Dictionary = _entries[entity_id]
	var entity := (entry["reference"] as WeakRef).get_ref() as Node3D
	if not is_instance_valid(entity) or entity.is_queued_for_deletion():
		_remove_entity(entity_id, false)
		return null
	return entity


func entities_owned_by(owner_id: String) -> Array[Node3D]:
	_prune_invalid_entities()
	var result: Array[Node3D] = []
	if not _is_valid_identifier(owner_id):
		return result
	var entity_ids: Array = _entries.keys()
	entity_ids.sort()
	for entity_id_value in entity_ids:
		var entity_id := str(entity_id_value)
		var entry: Dictionary = _entries[entity_id]
		if str(entry["owner_id"]) != owner_id:
			continue
		var entity := resolve_entity(entity_id)
		if entity != null:
			result.append(entity)
	return result


func serialized_entities() -> Array[Dictionary]:
	_prune_invalid_entities()
	var serialized: Array[Dictionary] = []
	var entity_ids: Array = _entries.keys()
	entity_ids.sort()
	for entity_id_value in entity_ids:
		var entity_id := str(entity_id_value)
		var entity := resolve_entity(entity_id)
		if entity == null or not entity.has_method("serialize_state"):
			continue
		if (
			entity.has_method("should_serialize_state")
			and not bool(entity.call("should_serialize_state"))
		):
			continue
		var state: Variant = entity.call("serialize_state")
		if typeof(state) != TYPE_DICTIONARY:
			continue
		var state_dictionary: Dictionary = state
		var entry: Dictionary = _entries[entity_id]
		(
			serialized
			. append(
				{
					"entity_id": entity_id,
					"kind": str(entry["kind"]),
					"state": state_dictionary.duplicate(true),
				}
			)
		)
	return serialized


func restore_serialized_entities(entities: Variant) -> Dictionary:
	if typeof(entities) != TYPE_ARRAY or entities.size() > MAX_ENTITIES:
		return _failure("entity restore request is outside the bounded range")
	var restored_count := 0
	for entity_value in entities:
		if typeof(entity_value) != TYPE_DICTIONARY:
			return _failure("entity restore request contains a malformed entry")
		var serialized: Dictionary = entity_value
		var entity_id := str(serialized.get("entity_id", ""))
		var kind := str(serialized.get("kind", ""))
		var entity := resolve_entity(entity_id)
		if entity == null:
			return _failure("saved entity identity is not registered in this world")
		var entry: Dictionary = _entries[entity_id]
		if kind != str(entry["kind"]) or not entity.has_method("restore_state"):
			return _failure("saved entity kind is incompatible with the registered node")
		if not bool(entity.call("restore_state", serialized.get("state", {}))):
			return _failure("saved entity state was rejected by its runtime node")
		restored_count += 1
	return {"ok": true, "restored_count": restored_count}


func registered_count() -> int:
	_prune_invalid_entities()
	return _entries.size()


func unregister_entity(entity_id: String) -> bool:
	return _remove_entity(entity_id, true)


func _on_entity_tree_exiting(entity_id: String) -> void:
	call_deferred("_resolve_entity_tree_exit", entity_id)


func _resolve_entity_tree_exit(entity_id: String) -> void:
	if not _entries.has(entity_id):
		return
	var entry: Dictionary = _entries[entity_id]
	var entity := (entry["reference"] as WeakRef).get_ref() as Node3D
	if (
		not is_instance_valid(entity)
		or entity.is_queued_for_deletion()
		or not entity.is_inside_tree()
	):
		_remove_entity(entity_id, false)
		return
	var callback: Callable = entry["tree_exiting_callback"]
	if not entity.tree_exiting.is_connected(callback):
		entity.tree_exiting.connect(callback, CONNECT_ONE_SHOT)


func _prune_invalid_entities() -> void:
	for entity_id_value in _entries.keys().duplicate():
		var entity_id := str(entity_id_value)
		var entry: Dictionary = _entries[entity_id]
		var entity := (entry["reference"] as WeakRef).get_ref() as Node3D
		if not is_instance_valid(entity) or entity.is_queued_for_deletion():
			_remove_entity(entity_id, false)


func _remove_entity(entity_id: String, disconnect_tree_exiting: bool) -> bool:
	if not _entries.has(entity_id):
		return false
	var entry: Dictionary = _entries[entity_id]
	_entries.erase(entity_id)
	var entity := (entry["reference"] as WeakRef).get_ref() as Node3D
	if is_instance_valid(entity):
		var callback: Callable = entry["tree_exiting_callback"]
		if disconnect_tree_exiting and entity.tree_exiting.is_connected(callback):
			entity.tree_exiting.disconnect(callback)
		_remove_metadata_if_owned(entity, ENTITY_ID_META, entity_id)
		_remove_metadata_if_owned(entity, ENTITY_KIND_META, str(entry["kind"]))
		_remove_metadata_if_owned(entity, ENTITY_OWNER_META, str(entry["owner_id"]))
	entity_unregistered.emit(entity_id)
	return true


func _remove_metadata_if_owned(entity: Node3D, metadata_key: StringName, expected: String) -> void:
	if entity.has_meta(metadata_key) and str(entity.get_meta(metadata_key)) == expected:
		entity.remove_meta(metadata_key)


static func _is_valid_identifier(value: String) -> bool:
	if value.is_empty() or value.length() > MAX_IDENTIFIER_LENGTH or value != value.strip_edges():
		return false
	for character in value:
		var codepoint := character.unicode_at(0)
		var is_digit := codepoint >= 48 and codepoint <= 57
		var is_uppercase := codepoint >= 65 and codepoint <= 90
		var is_lowercase := codepoint >= 97 and codepoint <= 122
		if not (is_digit or is_uppercase or is_lowercase or codepoint in [45, 46, 58, 95]):
			return false
	return true


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
