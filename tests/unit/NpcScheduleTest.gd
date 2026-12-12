class_name NpcScheduleTest
extends GdUnitTestSuite

const Schedule = preload("res://src/entities/npc_schedule.gd")
const Resident = preload("res://src/entities/npc_agent.gd")


func test_schedule_resolves_wrapping_windows_deterministically() -> void:
	var schedule := Schedule.new()
	var configured := schedule.configure(_weekday_schedule())
	assert_bool(bool(configured.get("ok", false))).is_true()
	assert_str(schedule.activity_at(0.0)).is_equal("rest")
	assert_str(schedule.activity_at(6.0)).is_equal("wander")
	assert_str(schedule.activity_at(13.5)).is_equal("work")
	assert_str(schedule.activity_at(20.0)).is_equal("wander")
	assert_str(schedule.activity_at(22.0)).is_equal("rest")
	assert_str(schedule.activity_at(24.0)).is_equal("rest")
	assert_str(schedule.activity_at(-1.0)).is_equal("idle")


func test_invalid_schedule_is_bounded_and_navigation_falls_back_to_idle() -> void:
	var schedule := Schedule.new()
	assert_bool(bool(schedule.configure(_weekday_schedule()).get("ok", false))).is_true()
	var invalid := [{"start_hour": 25.0, "end_hour": 6.0, "activity": "wander"}]
	assert_bool(bool(schedule.configure(invalid).get("ok", true))).is_false()
	assert_str(schedule.activity_at(13.0)).is_equal("work")

	var excessive_windows: Array[Dictionary] = []
	for _index in range(Schedule.MAX_WINDOWS + 1):
		excessive_windows.append({"start_hour": 0.0, "end_hour": 1.0, "activity": "rest"})
	assert_bool(bool(schedule.configure(excessive_windows).get("ok", true))).is_false()

	var resident := Resident.new()
	auto_free(resident)
	assert_bool(bool(resident.configure_schedule(_weekday_schedule()).get("ok", false))).is_true()
	assert_bool(resident.set_patrol_points([Vector3(2.0, 0.0, 2.0)])).is_true()
	assert_str(resident.evaluate_activity(7.0, false)).is_equal("idle")
	assert_bool(resident.navigation_fallback).is_true()
	assert_str(resident.evaluate_activity(7.0, true)).is_equal("wander")
	assert_bool(resident.navigation_fallback).is_false()


func _weekday_schedule() -> Array[Dictionary]:
	return [
		{"start_hour": 22.0, "end_hour": 6.0, "activity": "rest"},
		{"start_hour": 6.0, "end_hour": 8.0, "activity": "wander"},
		{"start_hour": 8.0, "end_hour": 17.0, "activity": "work"},
		{"start_hour": 17.0, "end_hour": 22.0, "activity": "wander"},
	]
