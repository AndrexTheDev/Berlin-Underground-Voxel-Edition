class_name WorldClockTest
extends GdUnitTestSuite

const Clock = preload("res://src/gameplay/world_clock.gd")


func test_time_dilation_changes_only_logical_time_and_pauses_cleanly() -> void:
	var engine_time_scale_before := Engine.time_scale
	var clock := Clock.new()
	clock.set_time_seconds(0.0)
	assert_bool(clock.set_time_scale_index(4)).is_true()
	clock.advance_real_seconds(10.0)
	assert_bool(is_equal_approx(clock.game_time_seconds, 40.0)).is_true()
	var before_pause := clock.game_time_seconds
	assert_bool(clock.toggle_pause()).is_true()
	clock.advance_real_seconds(100.0)
	assert_bool(is_equal_approx(clock.game_time_seconds, before_pause)).is_true()
	assert_bool(clock.set_time_scale_index(5)).is_false()
	assert_bool(is_equal_approx(Engine.time_scale, engine_time_scale_before)).is_true()
	clock.free()


func test_day_night_and_clock_format_are_deterministic() -> void:
	var clock := Clock.new()
	assert_str(clock.formatted_time()).is_equal("08:00")
	assert_int(clock.day_number()).is_equal(1)
	assert_bool(clock.set_time_seconds(0.0)).is_true()
	assert_str(clock.formatted_time()).is_equal("00:00")
	assert_bool(is_equal_approx(clock.daylight_factor(), 0.0)).is_true()
	assert_bool(clock.set_time_seconds(clock.day_length_seconds * 0.5)).is_true()
	assert_str(clock.formatted_time()).is_equal("12:00")
	assert_bool(is_equal_approx(clock.daylight_factor(), 1.0)).is_true()
	assert_bool(clock.set_time_seconds(clock.day_length_seconds)).is_true()
	assert_int(clock.day_number()).is_equal(2)
	clock.free()


func test_rejects_invalid_saved_time() -> void:
	var clock := Clock.new()
	assert_bool(clock.set_time_seconds(-1.0)).is_false()
	assert_bool(clock.set_time_seconds(INF)).is_false()
	clock.free()
