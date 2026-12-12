class_name WorldClock
extends Node

signal changed(hour: float, day: int, time_scale: float, paused: bool)

## Logical in-world clock; this deliberately never changes Engine.time_scale or physics ticks.
const TIME_SCALES := [0.25, 0.5, 1.0, 2.0, 4.0]
const SECONDS_PER_DAY := 1200.0

@export_range(60.0, 86400.0, 60.0) var day_length_seconds := SECONDS_PER_DAY
@export var starts_paused := false

var game_time_seconds := SECONDS_PER_DAY / 3.0
var scale_index := 2
var paused := false
var _last_emitted_minute := -1


func _ready() -> void:
	paused = starts_paused
	_emit_changed(true)


func _process(real_delta: float) -> void:
	advance_real_seconds(real_delta)


func advance_real_seconds(real_delta: float) -> void:
	if paused or not is_finite(real_delta) or real_delta <= 0.0:
		return
	game_time_seconds += real_delta * time_scale()
	_emit_changed(false)


func time_scale() -> float:
	return float(TIME_SCALES[scale_index])


func hour_of_day() -> float:
	var hours := game_time_seconds / _safe_day_length_seconds() * 24.0
	return fposmod(hours, 24.0)


func day_number() -> int:
	return int(floor(game_time_seconds / _safe_day_length_seconds())) + 1


func daylight_factor() -> float:
	var solar_phase := (hour_of_day() - 6.0) / 12.0 * PI
	return clampf(sin(solar_phase), 0.0, 1.0)


func formatted_time() -> String:
	var whole_minutes := int(floor(hour_of_day() * 60.0))
	return "%02d:%02d" % [floori(float(whole_minutes) / 60.0) % 24, whole_minutes % 60]


func formatted_time_scale() -> String:
	return "×" + str(time_scale())


func increase_time_scale() -> float:
	scale_index = mini(scale_index + 1, TIME_SCALES.size() - 1)
	_emit_changed(true)
	return time_scale()


func decrease_time_scale() -> float:
	scale_index = maxi(scale_index - 1, 0)
	_emit_changed(true)
	return time_scale()


func set_time_scale_index(value: int) -> bool:
	if value < 0 or value >= TIME_SCALES.size():
		return false
	scale_index = value
	_emit_changed(true)
	return true


func toggle_pause() -> bool:
	paused = not paused
	_emit_changed(true)
	return paused


func set_paused(value: bool) -> void:
	if paused == value:
		return
	paused = value
	_emit_changed(true)


func set_time_seconds(value: float) -> bool:
	if not is_finite(value) or value < 0.0 or value > 1.0e12:
		return false
	game_time_seconds = value
	_last_emitted_minute = -1
	_emit_changed(true)
	return true


func _emit_changed(force: bool) -> void:
	var safe_day_length := _safe_day_length_seconds()
	var current_minute := int(floor(game_time_seconds / safe_day_length * 1440.0))
	if not force and current_minute == _last_emitted_minute:
		return
	_last_emitted_minute = current_minute
	changed.emit(hour_of_day(), day_number(), time_scale(), paused)


func _safe_day_length_seconds() -> float:
	return maxf(60.0, day_length_seconds)
