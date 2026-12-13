class_name VehicleController
extends CharacterBody3D

const MAX_PERSISTED_COORDINATE := 1000000.0
const MAX_PERSISTED_ODOMETER_M := 10000000000.0
const MAX_SPEED_MPS := 20.0
const MAX_ENTER_DISTANCE_M := 4.0
const WHEEL_RADIUS_M := 0.3

@export var entity_id := "vehicle:demo:car"
@export_range(2.0, MAX_SPEED_MPS, 0.5) var max_speed_mps := 10.0
@export_range(1.0, 16.0, 0.5) var acceleration_mps2 := 6.0
@export_range(0.5, 3.0, 0.1) var steering_radians_per_second := 1.4
@export_range(1.0, MAX_ENTER_DISTANCE_M, 0.25) var enter_distance_m := 3.5

var current_driver: PlayerController
var odometer_m := 0.0
var _driver_previous_parent: Node
var _driver_previous_visible := true
var _driver_previous_collision_layer := 0
var _driver_previous_collision_mask := 0
var _driver_previous_physics := true
var _driver_previous_input := true
var _interactor_previous_process := true
var _interactor_previous_physics := true
var _interactor_previous_input := true
var _gravity := 9.8

@onready var _driver_seat: Marker3D = $DriverSeat
@onready var _exit_marker: Marker3D = $ExitMarker
@onready var _vehicle_camera: Camera3D = $VehicleCamera
@onready var _wheel_meshes: Array[MeshInstance3D] = [
	get_node("KenneyTruck/wheel-front-left") as MeshInstance3D,
	get_node("KenneyTruck/wheel-front-right") as MeshInstance3D,
	get_node("KenneyTruck/wheel-back-left") as MeshInstance3D,
	get_node("KenneyTruck/wheel-back-right") as MeshInstance3D,
]


func _ready() -> void:
	collision_layer = 8
	collision_mask = 3
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))


func try_enter_driver(driver: PlayerController) -> Dictionary:
	if current_driver != null and is_instance_valid(current_driver):
		return _failure("vehicle already has a driver")
	if not is_instance_valid(driver) or driver.is_queued_for_deletion():
		return _failure("player is not available")
	if not is_instance_valid(_driver_seat) or not is_instance_valid(_vehicle_camera):
		return _failure("vehicle is missing its driver seat or camera")
	var distance := global_position.distance_to(driver.global_position)
	if not is_finite(distance) or distance > enter_distance_m:
		return _failure("player is too far away to enter the vehicle")
	var previous_parent := driver.get_parent()
	if previous_parent == null or previous_parent == self:
		return _failure("player has no safe parent for vehicle handoff")

	_driver_previous_parent = previous_parent
	_driver_previous_visible = driver.visible
	_driver_previous_collision_layer = driver.collision_layer
	_driver_previous_collision_mask = driver.collision_mask
	_driver_previous_physics = driver.is_physics_processing()
	_driver_previous_input = driver.is_processing_unhandled_input()
	_interactor_previous_process = driver.interactor.is_processing()
	_interactor_previous_physics = driver.interactor.is_physics_processing()
	_interactor_previous_input = driver.interactor.is_processing_unhandled_input()
	previous_parent.remove_child(driver)
	add_child(driver)
	driver.global_transform = _driver_seat.global_transform
	driver.visible = false
	driver.collision_layer = 0
	driver.collision_mask = 0
	driver.set_physics_process(false)
	driver.set_process_unhandled_input(false)
	driver.interactor.set_process(false)
	driver.interactor.set_physics_process(false)
	driver.interactor.set_process_unhandled_input(false)
	driver.camera.current = false
	current_driver = driver
	_vehicle_camera.current = true
	return {"ok": true, "vehicle_id": entity_id}


func try_exit_driver() -> Dictionary:
	if current_driver == null or not is_instance_valid(current_driver):
		current_driver = null
		return _failure("vehicle has no active driver")
	if not is_instance_valid(_exit_marker):
		return _failure("vehicle is missing its safe exit marker")
	_restore_driver(_exit_marker.global_transform)
	return {"ok": true, "vehicle_id": entity_id}


func serialize_state() -> Dictionary:
	return {
		"position_x": global_position.x,
		"position_y": global_position.y,
		"position_z": global_position.z,
		"rotation_y": rotation.y,
		"odometer_m": odometer_m,
	}


func restore_state(state: Variant) -> bool:
	if current_driver != null or typeof(state) != TYPE_DICTIONARY:
		return false
	var values: Dictionary = state
	var position_x: Variant = values.get("position_x")
	var position_y: Variant = values.get("position_y")
	var position_z: Variant = values.get("position_z")
	var rotation_y: Variant = values.get("rotation_y")
	var saved_odometer: Variant = values.get("odometer_m")
	if (
		not _is_finite_number(position_x)
		or not _is_finite_number(position_y)
		or not _is_finite_number(position_z)
		or not _is_finite_number(rotation_y)
		or not _is_finite_number(saved_odometer)
	):
		return false
	if (
		absf(float(position_x)) > MAX_PERSISTED_COORDINATE
		or absf(float(position_y)) > MAX_PERSISTED_COORDINATE
		or absf(float(position_z)) > MAX_PERSISTED_COORDINATE
		or absf(float(rotation_y)) > 1000000.0
		or float(saved_odometer) < 0.0
		or float(saved_odometer) > MAX_PERSISTED_ODOMETER_M
	):
		return false
	global_position = Vector3(float(position_x), float(position_y), float(position_z))
	rotation.y = float(rotation_y)
	odometer_m = float(saved_odometer)
	return true


func _physics_process(delta: float) -> void:
	if current_driver == null or not is_instance_valid(current_driver):
		return
	var input_direction := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	rotate_y(-input_direction.x * steering_radians_per_second * delta)
	var forward: Vector3 = -global_transform.basis.z
	var target_velocity: Vector3 = forward * (-input_direction.y * max_speed_mps)
	velocity.x = move_toward(velocity.x, target_velocity.x, acceleration_mps2 * delta)
	velocity.z = move_toward(velocity.z, target_velocity.z, acceleration_mps2 * delta)
	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= _gravity * delta
	var previous_position := global_position
	move_and_slide()
	odometer_m += previous_position.distance_to(global_position)
	var signed_speed := velocity.dot(forward)
	_animate_wheels(signed_speed, delta)


func _animate_wheels(signed_speed_mps: float, delta: float) -> void:
	if not is_finite(signed_speed_mps) or not is_finite(delta) or delta <= 0.0:
		return
	var wheel_rotation := -signed_speed_mps * delta / WHEEL_RADIUS_M
	for wheel in _wheel_meshes:
		if is_instance_valid(wheel):
			wheel.rotate_object_local(Vector3.RIGHT, wheel_rotation)


func _exit_tree() -> void:
	if current_driver != null and is_instance_valid(current_driver):
		var fallback_transform := global_transform
		if is_instance_valid(_exit_marker):
			fallback_transform = _exit_marker.global_transform
		_restore_driver(fallback_transform)


func _restore_driver(exit_transform: Transform3D) -> void:
	var driver := current_driver
	if not is_instance_valid(driver):
		current_driver = null
		return
	var destination_parent := _driver_previous_parent
	if not is_instance_valid(destination_parent) or destination_parent == self:
		destination_parent = get_tree().root if get_tree() != null else null
	remove_child(driver)
	if destination_parent != null:
		destination_parent.add_child(driver)
	driver.global_transform = exit_transform
	driver.visible = _driver_previous_visible
	driver.collision_layer = _driver_previous_collision_layer
	driver.collision_mask = _driver_previous_collision_mask
	driver.set_physics_process(_driver_previous_physics)
	driver.set_process_unhandled_input(_driver_previous_input)
	driver.interactor.set_process(_interactor_previous_process)
	driver.interactor.set_physics_process(_interactor_previous_physics)
	driver.interactor.set_process_unhandled_input(_interactor_previous_input)
	driver.camera.current = true
	_vehicle_camera.current = false
	current_driver = null
	_driver_previous_parent = null


static func _is_finite_number(value: Variant) -> bool:
	return (typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT) and is_finite(float(value))


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
