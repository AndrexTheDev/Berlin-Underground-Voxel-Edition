class_name InputActionsTest
extends GdUnitTestSuite

const WorldScene = preload("res://scenes/world.tscn")

const KEY_BINDINGS := {
	"move_forward": KEY_W,
	"move_back": KEY_S,
	"move_left": KEY_A,
	"move_right": KEY_D,
	"jump": KEY_SPACE,
	"sprint": KEY_SHIFT,
	"pause": KEY_ESCAPE,
	"select_concrete": KEY_1,
	"select_asphalt": KEY_2,
	"select_brick": KEY_3,
	"select_wood": KEY_4,
	"select_glass": KEY_5,
	"select_soil": KEY_6,
	"select_water": KEY_7,
	"select_workbench": KEY_8,
	"cycle_tool": KEY_Q,
	"inventory_toggle": KEY_I,
	"open_crafting": KEY_E,
	"vehicle_interact": KEY_F,
	"space_interact": KEY_G,
	"time_slower": KEY_MINUS,
	"time_faster": KEY_EQUAL,
	"clock_pause": KEY_P,
}

const MOUSE_BINDINGS := {
	"voxel_break": MOUSE_BUTTON_LEFT,
	"voxel_place": MOUSE_BUTTON_RIGHT,
}


func test_default_bindings_match_documented_controls_and_are_idempotent() -> void:
	InputActions.ensure_defaults()
	var event_counts: Dictionary = {}

	for action_name: String in KEY_BINDINGS:
		assert_bool(InputMap.has_action(action_name)).is_true()
		assert_bool(_has_physical_key(action_name, KEY_BINDINGS[action_name])).is_true()
		event_counts[action_name] = InputMap.action_get_events(action_name).size()

	for action_name: String in MOUSE_BINDINGS:
		assert_bool(InputMap.has_action(action_name)).is_true()
		assert_bool(_has_mouse_button(action_name, MOUSE_BINDINGS[action_name])).is_true()
		event_counts[action_name] = InputMap.action_get_events(action_name).size()

	InputActions.ensure_defaults()
	for action_name: String in event_counts:
		assert_int(InputMap.action_get_events(action_name).size()).is_equal(
			int(event_counts[action_name])
		)


func test_mouse_click_recaptures_cursor_while_driving() -> void:
	WorldLaunchConfig.next_index_path = WorldLaunchConfig.DEMO_INDEX_PATH
	var session := WorldScene.instantiate() as Node3D
	auto_free(session)
	add_child(session)
	assert_bool(bool(session.get("_session_ready"))).is_true()

	var player := session.get_node("Player") as PlayerController
	var vehicle := session.get_node("Vehicle") as VehicleController
	vehicle.global_position = player.global_position
	var enter_result := vehicle.try_enter_driver(player)
	assert_bool(bool(enter_result.get("ok", false))).is_true()

	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	var click_event := InputEventMouseButton.new()
	click_event.button_index = MOUSE_BUTTON_LEFT
	click_event.pressed = true
	session.call("_unhandled_input", click_event)
	assert_int(Input.get_mouse_mode()).is_equal(Input.MOUSE_MODE_CAPTURED)

	var exit_result := vehicle.try_exit_driver()
	assert_bool(bool(exit_result.get("ok", false))).is_true()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _has_physical_key(action_name: String, key_code: Key) -> bool:
	for event in InputMap.action_get_events(action_name):
		if event is InputEventKey and event.physical_keycode == key_code:
			return true
	return false


func _has_mouse_button(action_name: String, button_index: MouseButton) -> bool:
	for event in InputMap.action_get_events(action_name):
		if event is InputEventMouseButton and event.button_index == button_index:
			return true
	return false
