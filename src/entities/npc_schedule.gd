class_name NpcSchedule
extends RefCounted

## Small, deterministic NPC schedule; malformed or excessive schedules fall back to idle.
const MAX_WINDOWS := 16
const VALID_ACTIVITIES := ["idle", "rest", "work", "wander", "social"]
const HOURS_PER_DAY := 24.0

var _windows: Array[Dictionary] = []
var _configured := false


func configure(windows: Variant) -> Dictionary:
	if typeof(windows) != TYPE_ARRAY or windows.size() > MAX_WINDOWS:
		return _failure("NPC schedule must contain at most %d windows" % MAX_WINDOWS)
	var normalized_windows: Array[Dictionary] = []
	for window_value in windows:
		if typeof(window_value) != TYPE_DICTIONARY:
			return _failure("NPC schedule contains a malformed window")
		var window: Dictionary = window_value
		var start_value: Variant = window.get("start_hour")
		var end_value: Variant = window.get("end_hour")
		var activity_value: Variant = window.get("activity")
		if (
			not _is_finite_number(start_value)
			or not _is_finite_number(end_value)
			or typeof(activity_value) != TYPE_STRING
		):
			return _failure("NPC schedule window is missing valid time or activity fields")
		var start_hour := float(start_value)
		var end_hour := float(end_value)
		var activity := str(activity_value)
		if (
			start_hour < 0.0
			or start_hour >= HOURS_PER_DAY
			or end_hour <= 0.0
			or end_hour > HOURS_PER_DAY
			or is_equal_approx(start_hour, end_hour)
			or not VALID_ACTIVITIES.has(activity)
		):
			return _failure("NPC schedule window is outside its safe range")
		normalized_windows.append(
			{"start_hour": start_hour, "end_hour": end_hour, "activity": activity}
		)
	_windows = normalized_windows
	_configured = true
	return {"ok": true, "window_count": _windows.size()}


func activity_at(hour: float) -> String:
	if not _configured or not is_finite(hour) or hour < 0.0 or hour > HOURS_PER_DAY:
		return "idle"
	var normalized_hour := fposmod(hour, HOURS_PER_DAY)
	for window in _windows:
		var start_hour := float(window["start_hour"])
		var end_hour := float(window["end_hour"])
		var matches_window := false
		if start_hour < end_hour:
			matches_window = normalized_hour >= start_hour and normalized_hour < end_hour
		else:
			matches_window = normalized_hour >= start_hour or normalized_hour < end_hour
		if matches_window:
			return str(window["activity"])
	return "idle"


func effective_activity(hour: float, navigation_available: bool) -> String:
	var scheduled_activity := activity_at(hour)
	if scheduled_activity == "wander" and not navigation_available:
		return "idle"
	return scheduled_activity


static func _is_finite_number(value: Variant) -> bool:
	return (typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT) and is_finite(float(value))


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
