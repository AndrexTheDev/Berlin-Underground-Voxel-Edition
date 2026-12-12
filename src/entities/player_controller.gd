class_name PlayerController
extends CharacterBody3D

const SpaceIds = preload("res://src/entities/world_space_ids.gd")
const MAX_PERSISTED_COORDINATE_M := 1000000.0

@export_range(2.0, 12.0, 0.5) var walk_speed := 5.0
@export_range(1.0, 2.5, 0.1) var sprint_multiplier := 1.5
@export_range(4.0, 10.0, 0.25) var jump_speed := 6.0
@export_range(0.0005, 0.01, 0.0005) var mouse_sensitivity := 0.0025

var voxel_world: VoxelWorld
var current_space_id := SpaceIds.EXTERIOR
var _gravity := 9.8

@onready var camera: Camera3D = $Camera3D
@onready var interactor: VoxelInteractor = $VoxelInteractor


func _ready() -> void:
	InputActions.ensure_defaults()
	add_to_group("player")
	collision_layer = 2
	collision_mask = 13
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))


func configure(world: VoxelWorld, inventory_state: InventoryState = null) -> void:
	voxel_world = world
	interactor.configure(world, self, camera, inventory_state)
	world.set_player(self)
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func should_serialize_state() -> bool:
	var vehicle_parent := get_parent() as VehicleController
	return vehicle_parent == null or vehicle_parent.current_driver != self


func serialize_state() -> Dictionary:
	return {
		"position_x": global_position.x,
		"position_y": global_position.y,
		"position_z": global_position.z,
		"rotation_y": rotation.y,
		"camera_pitch": camera.rotation.x,
		"space_id": current_space_id,
	}


func restore_state(state: Variant) -> bool:
	if typeof(state) != TYPE_DICTIONARY:
		return false
	var values: Dictionary = state
	var position_x: Variant = values.get("position_x")
	var position_y: Variant = values.get("position_y")
	var position_z: Variant = values.get("position_z")
	var rotation_y: Variant = values.get("rotation_y")
	var saved_pitch: Variant = values.get("camera_pitch", 0.0)
	var saved_space_id: Variant = values.get("space_id", SpaceIds.EXTERIOR)
	if (
		not _is_finite_number(position_x)
		or not _is_finite_number(position_y)
		or not _is_finite_number(position_z)
		or not _is_finite_number(rotation_y)
		or not _is_finite_number(saved_pitch)
		or not SpaceIds.is_supported(saved_space_id)
	):
		return false
	if (
		absf(float(position_x)) > MAX_PERSISTED_COORDINATE_M
		or absf(float(position_y)) > MAX_PERSISTED_COORDINATE_M
		or absf(float(position_z)) > MAX_PERSISTED_COORDINATE_M
		or absf(float(rotation_y)) > 1000000.0
		or float(saved_pitch) < deg_to_rad(-85.0)
		or float(saved_pitch) > deg_to_rad(85.0)
	):
		return false
	global_position = Vector3(float(position_x), float(position_y), float(position_z))
	rotation.y = float(rotation_y)
	camera.rotation.x = float(saved_pitch)
	current_space_id = str(saved_space_id)
	velocity = Vector3.ZERO
	return true


static func _is_finite_number(value: Variant) -> bool:
	return (typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT) and is_finite(float(value))


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		var mouse_mode := Input.get_mouse_mode()
		Input.set_mouse_mode(
			(
				Input.MOUSE_MODE_VISIBLE
				if mouse_mode == Input.MOUSE_MODE_CAPTURED
				else Input.MOUSE_MODE_CAPTURED
			)
		)
		get_viewport().set_input_as_handled()
	elif (
		event is InputEventMouseButton
		and event.pressed
		and Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED
	):
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		rotation.y -= event.relative.x * mouse_sensitivity
		camera.rotation.x = clampf(
			camera.rotation.x - event.relative.y * mouse_sensitivity,
			deg_to_rad(-85.0),
			deg_to_rad(85.0)
		)


func _physics_process(delta: float) -> void:
	if Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
		velocity.x = move_toward(velocity.x, 0.0, walk_speed * delta * 4.0)
		velocity.z = move_toward(velocity.z, 0.0, walk_speed * delta * 4.0)
		if not is_on_floor():
			velocity.y -= _gravity * delta
		move_and_slide()
		return

	var input_direction := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var camera_right := camera.global_transform.basis.x
	var camera_forward := camera.global_transform.basis.z
	camera_right.y = 0.0
	camera_forward.y = 0.0
	var move_direction := (
		camera_right.normalized() * input_direction.x
		+ camera_forward.normalized() * input_direction.y
	)
	move_direction = move_direction.normalized()
	var speed := walk_speed * (sprint_multiplier if Input.is_action_pressed("sprint") else 1.0)
	velocity.x = move_direction.x * speed
	velocity.z = move_direction.z * speed
	if is_on_floor():
		if Input.is_action_just_pressed("jump"):
			velocity.y = jump_speed
	else:
		velocity.y -= _gravity * delta
	move_and_slide()
