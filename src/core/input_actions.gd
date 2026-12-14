class_name InputActions
extends RefCounted


## Registers the default movement, voxel, inventory, crafting, and clock controls.
static func ensure_defaults() -> void:
	_add_key("move_forward", KEY_W)
	_add_key("move_back", KEY_S)
	_add_key("move_left", KEY_A)
	_add_key("move_right", KEY_D)
	_add_key("jump", KEY_SPACE)
	_add_key("sprint", KEY_SHIFT)
	_add_key("pause", KEY_ESCAPE)
	_add_mouse_button("voxel_break", MOUSE_BUTTON_LEFT)
	_add_mouse_button("voxel_place", MOUSE_BUTTON_RIGHT)
	_add_key("select_concrete", KEY_1)
	_add_key("select_asphalt", KEY_2)
	_add_key("select_brick", KEY_3)
	_add_key("select_wood", KEY_4)
	_add_key("select_glass", KEY_5)
	_add_key("select_soil", KEY_6)
	_add_key("select_water", KEY_7)
	_add_key("select_workbench", KEY_8)
	_add_key("cycle_tool", KEY_Q)
	_add_key("inventory_toggle", KEY_I)
	_add_key("open_crafting", KEY_E)
	_add_key("vehicle_interact", KEY_F)
	_add_key("space_interact", KEY_G)
	_add_key("time_slower", KEY_MINUS)
	_add_key("time_faster", KEY_EQUAL)
	_add_key("clock_pause", KEY_P)


static func is_mouse_recapture_click(
	event: InputEvent, mouse_mode: int, is_vehicle_driver: bool
) -> bool:
	return (
		event is InputEventMouseButton
		and event.pressed
		and mouse_mode != Input.MOUSE_MODE_CAPTURED
		and is_vehicle_driver
	)


static func _add_key(action_name: String, key_code: Key) -> void:
	_ensure_action(action_name)
	for existing_event in InputMap.action_get_events(action_name):
		if existing_event is InputEventKey and existing_event.physical_keycode == key_code:
			return
	var event := InputEventKey.new()
	event.physical_keycode = key_code
	InputMap.action_add_event(action_name, event)


static func _add_mouse_button(action_name: String, button_index: MouseButton) -> void:
	_ensure_action(action_name)
	for existing_event in InputMap.action_get_events(action_name):
		if existing_event is InputEventMouseButton and existing_event.button_index == button_index:
			return
	var event := InputEventMouseButton.new()
	event.button_index = button_index
	InputMap.action_add_event(action_name, event)


static func _ensure_action(action_name: String) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
