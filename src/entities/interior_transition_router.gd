class_name InteriorTransitionRouter
extends Node3D

const SPACE_IDS = preload("res://src/entities/world_space_ids.gd")
const MAX_INTERACTION_DISTANCE_M := 3.0
const MAX_TRANSITION_COORDINATE_M := 1000000.0

@export var enabled := false
@export var first_space_id := SPACE_IDS.EXTERIOR
@export var second_space_id := SPACE_IDS.DEMO_COURTYARD

@onready var _first_interaction: Marker3D = $FirstInteraction
@onready var _second_interaction: Marker3D = $SecondInteraction
@onready var _first_arrival: Marker3D = $FirstArrival
@onready var _second_arrival: Marker3D = $SecondArrival


func interaction_distance(player: PlayerController) -> float:
	if (
		not enabled
		or not _valid_space_pair()
		or not is_instance_valid(player)
		or player.is_queued_for_deletion()
	):
		return INF
	var source_marker := _source_marker(player.current_space_id)
	if not _valid_marker(source_marker):
		return INF
	var distance := player.global_position.distance_to(source_marker.global_position)
	return distance if is_finite(distance) else INF


func is_within_interaction_range(player: PlayerController) -> bool:
	return interaction_distance(player) <= MAX_INTERACTION_DISTANCE_M


# gdlint: disable=max-returns
func try_toggle_space(player: PlayerController) -> Dictionary:
	if not enabled:
		return _failure("this world has no configured interior")
	if not _valid_space_pair():
		return _failure("interior transition space identities are invalid")
	if not is_instance_valid(player) or player.is_queued_for_deletion():
		return _failure("player is not available")
	var source_marker := _source_marker(player.current_space_id)
	var destination_marker := _arrival_marker(player.current_space_id)
	var target_space_id := _other_space_id(player.current_space_id)
	if target_space_id.is_empty():
		return _failure("player is in an unknown space")
	if not _valid_marker(source_marker) or not _valid_marker(destination_marker):
		return _failure("interior transition markers are unavailable")
	var distance := interaction_distance(player)
	if distance > MAX_INTERACTION_DISTANCE_M:
		return _failure("move closer to the entrance")
	var destination := destination_marker.global_transform
	if not _is_safe_transform(destination):
		return _failure("interior arrival transform is outside its safe range")
	player.global_transform = destination
	player.velocity = Vector3.ZERO
	player.camera.rotation.x = 0.0
	player.current_space_id = target_space_id
	return {"ok": true, "space_id": target_space_id}


func supports_space(space_id: Variant) -> bool:
	return (
		enabled
		and _valid_space_pair()
		and (space_id == first_space_id or space_id == second_space_id)
	)


func _source_marker(space_id: String) -> Marker3D:
	if space_id == first_space_id:
		return _first_interaction
	if space_id == second_space_id:
		return _second_interaction
	return null


func _arrival_marker(space_id: String) -> Marker3D:
	if space_id == first_space_id:
		return _second_arrival
	if space_id == second_space_id:
		return _first_arrival
	return null


func _other_space_id(space_id: String) -> String:
	if space_id == first_space_id:
		return second_space_id
	if space_id == second_space_id:
		return first_space_id
	return ""


func _valid_space_pair() -> bool:
	return (
		SPACE_IDS.is_supported(first_space_id)
		and SPACE_IDS.is_supported(second_space_id)
		and first_space_id != second_space_id
	)


func _valid_marker(marker: Marker3D) -> bool:
	return (
		is_instance_valid(marker)
		and marker.is_inside_tree()
		and not marker.is_queued_for_deletion()
	)


func _is_safe_transform(candidate_transform: Transform3D) -> bool:
	var candidate_origin := candidate_transform.origin
	return (
		is_finite(candidate_origin.x)
		and is_finite(candidate_origin.y)
		and is_finite(candidate_origin.z)
		and absf(candidate_origin.x) <= MAX_TRANSITION_COORDINATE_M
		and absf(candidate_origin.y) <= MAX_TRANSITION_COORDINATE_M
		and absf(candidate_origin.z) <= MAX_TRANSITION_COORDINATE_M
	)


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
