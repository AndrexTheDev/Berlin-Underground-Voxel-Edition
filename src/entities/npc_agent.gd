class_name NpcAgent
extends CharacterBody3D

const ScheduleScript = preload("res://src/entities/npc_schedule.gd")
const MAX_PATROL_POINTS := 32

@export var entity_id := "npc:demo:resident"
@export var schedule_windows: Array[Dictionary] = [
	{"start_hour": 22.0, "end_hour": 6.0, "activity": "rest"},
	{"start_hour": 6.0, "end_hour": 8.0, "activity": "wander"},
	{"start_hour": 8.0, "end_hour": 17.0, "activity": "work"},
	{"start_hour": 17.0, "end_hour": 22.0, "activity": "wander"},
]
@export_range(0.25, 4.0, 0.25) var walk_speed := 1.5
@export var patrol_points: Array[Vector3] = []

var current_activity := "idle"
var navigation_fallback := false
var _schedule: NpcSchedule = ScheduleScript.new()
var _clock: WorldClock
var _patrol_points: Array[Vector3] = []
var _patrol_index := 0
var _has_navigation_target := false
var _navigation_failed := false
var _scheduled_activity := "idle"
var _gravity := 9.8

@onready var _navigation_agent: NavigationAgent3D = $NavigationAgent3D


func _ready() -> void:
	collision_layer = 4
	collision_mask = 3
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	configure_schedule(schedule_windows)
	set_patrol_points(patrol_points)


func configure_schedule(windows: Variant) -> Dictionary:
	return _schedule.configure(windows)


func set_patrol_points(points: Variant) -> bool:
	if typeof(points) != TYPE_ARRAY or points.size() > MAX_PATROL_POINTS:
		return false
	var normalized_points: Array[Vector3] = []
	for point_value in points:
		if typeof(point_value) != TYPE_VECTOR3:
			return false
		var point: Vector3 = point_value
		if not is_finite(point.x) or not is_finite(point.y) or not is_finite(point.z):
			return false
		normalized_points.append(point)
	_patrol_points = normalized_points
	_patrol_index = 0
	_has_navigation_target = false
	_navigation_failed = false
	return true


func configure_clock(clock: WorldClock) -> void:
	if _clock != null and is_instance_valid(_clock):
		if _clock.changed.is_connected(_on_clock_changed):
			_clock.changed.disconnect(_on_clock_changed)
	_clock = clock
	if _clock == null:
		current_activity = "idle"
		return
	if not _clock.changed.is_connected(_on_clock_changed):
		_clock.changed.connect(_on_clock_changed)
	evaluate_activity(_clock.hour_of_day(), _navigation_map_available())


func evaluate_activity(hour: float, navigation_available: bool) -> String:
	var scheduled := _schedule.activity_at(hour)
	if scheduled != _scheduled_activity:
		_scheduled_activity = scheduled
		_navigation_failed = false
		_has_navigation_target = false
	var can_wander := (
		scheduled == "wander"
		and navigation_available
		and not _patrol_points.is_empty()
		and not _navigation_failed
	)
	current_activity = scheduled if scheduled != "wander" or can_wander else "idle"
	navigation_fallback = scheduled == "wander" and current_activity == "idle"
	return current_activity


func serialize_state() -> Dictionary:
	return {
		"position_x": global_position.x,
		"position_y": global_position.y,
		"position_z": global_position.z,
		"rotation_y": rotation.y,
	}


func restore_state(state: Variant) -> bool:
	if typeof(state) != TYPE_DICTIONARY:
		return false
	var values: Dictionary = state
	var position_x: Variant = values.get("position_x")
	var position_y: Variant = values.get("position_y")
	var position_z: Variant = values.get("position_z")
	var rotation_y: Variant = values.get("rotation_y")
	if (
		not _is_finite_number(position_x)
		or not _is_finite_number(position_y)
		or not _is_finite_number(position_z)
		or not _is_finite_number(rotation_y)
	):
		return false
	if (
		absf(float(position_x)) > 1000000.0
		or absf(float(position_y)) > 1000000.0
		or absf(float(position_z)) > 1000000.0
		or absf(float(rotation_y)) > 1000000.0
	):
		return false
	global_position = Vector3(float(position_x), float(position_y), float(position_z))
	rotation.y = float(rotation_y)
	return true


func _physics_process(delta: float) -> void:
	if _clock == null or not is_instance_valid(_clock):
		return
	evaluate_activity(_clock.hour_of_day(), _navigation_map_available())
	if current_activity == "wander" and not _advance_navigation():
		_navigation_failed = true
		evaluate_activity(_clock.hour_of_day(), false)
	var horizontal_velocity := Vector3.ZERO
	if current_activity == "wander" and _navigation_map_available():
		var next_path_position := _navigation_agent.get_next_path_position()
		var direction := next_path_position - global_position
		direction.y = 0.0
		if direction.length_squared() > 0.01:
			horizontal_velocity = direction.normalized() * walk_speed
	velocity.x = horizontal_velocity.x
	velocity.z = horizontal_velocity.z
	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= _gravity * delta
	move_and_slide()


func _advance_navigation() -> bool:
	if not _navigation_map_available() or _patrol_points.is_empty():
		return false
	if not _has_navigation_target:
		_navigation_agent.target_position = _patrol_points[_patrol_index]
		_patrol_index = (_patrol_index + 1) % _patrol_points.size()
		_has_navigation_target = true
		return true
	if _navigation_agent.is_navigation_finished():
		if not _navigation_agent.is_target_reachable():
			return false
		_navigation_agent.target_position = _patrol_points[_patrol_index]
		_patrol_index = (_patrol_index + 1) % _patrol_points.size()
	return true


static func _is_finite_number(value: Variant) -> bool:
	return (typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT) and is_finite(float(value))


func _navigation_map_available() -> bool:
	if _navigation_agent == null or not _navigation_agent.is_inside_tree():
		return false
	var navigation_map := _navigation_agent.get_navigation_map()
	return navigation_map.is_valid() and NavigationServer3D.map_is_active(navigation_map)


func _on_clock_changed(hour: float, _day: int, _time_scale: float, _paused: bool) -> void:
	evaluate_activity(hour, _navigation_map_available())
