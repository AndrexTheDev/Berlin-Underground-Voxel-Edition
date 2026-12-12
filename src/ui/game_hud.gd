class_name GameHUD
extends CanvasLayer

const HOTBAR_MATERIALS := [1, 2, 3, 4, 5, 6, 7, ItemCatalog.WORKBENCH_MATERIAL_ID]

var interactor: VoxelInteractor
var inventory: InventoryState
var world_clock: WorldClock

var _root: Control
var _status_label: Label
var _clock_label: Label
var _weight_label: Label
var _selection_label: Label
var _tool_label: Label
var _inventory_panel: PanelContainer
var _inventory_weight_label: Label
var _inventory_grid: GridContainer
var _crafting_panel: PanelContainer
var _crafting_status_label: Label
var _hotbar_buttons: Array[Button] = []
var _inventory_buttons: Array[Button] = []
var _message_timer: Timer
var _menu_button: Button
var _default_message := (
	"WASD move · F vehicle · G nearby doorway · " + "E craft · I inventory · Esc mouse"
)


func _ready() -> void:
	add_to_group("game_hud")
	_build_interface()


func configure(
	_world: VoxelWorld,
	_player: PlayerController,
	voxel_interactor: VoxelInteractor,
	inventory_state: InventoryState,
	clock: WorldClock
) -> void:
	interactor = voxel_interactor
	inventory = inventory_state
	world_clock = clock
	if not interactor.selection_changed.is_connected(_on_selection_changed):
		interactor.selection_changed.connect(_on_selection_changed)
	if not interactor.tool_changed.is_connected(_on_tool_changed):
		interactor.tool_changed.connect(_on_tool_changed)
	if not interactor.interaction_result.is_connected(_on_interaction_result):
		interactor.interaction_result.connect(_on_interaction_result)
	if not interactor.crafting_menu_changed.is_connected(_on_crafting_menu_changed):
		interactor.crafting_menu_changed.connect(_on_crafting_menu_changed)
	if not inventory.changed.is_connected(_refresh_inventory):
		inventory.changed.connect(_refresh_inventory)
	if not world_clock.changed.is_connected(_on_clock_changed):
		world_clock.changed.connect(_on_clock_changed)
	_on_selection_changed(interactor.selected_material, "Concrete")
	_on_tool_changed(interactor.selected_tool_id, "Hands")
	_on_clock_changed(
		world_clock.hour_of_day(),
		world_clock.day_number(),
		world_clock.time_scale(),
		world_clock.paused
	)
	_refresh_inventory()
	if _status_label.text.is_empty():
		_status_label.text = _default_message


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("inventory_toggle"):
		_inventory_panel.visible = not _inventory_panel.visible


func show_message(message: String, is_error: bool = false) -> void:
	if _status_label == null:
		return
	_status_label.text = message
	_status_label.add_theme_color_override(
		"font_color", Color(1.0, 0.48, 0.35) if is_error else Color(0.78, 0.91, 0.86)
	)
	if _message_timer != null:
		_message_timer.stop()
		if not is_error:
			_message_timer.start(5.0)


func show_error(message: String) -> void:
	show_message(message, true)
	if _menu_button != null:
		_menu_button.visible = true


func _build_interface() -> void:
	_root = Control.new()
	_root.name = "Overlay"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_root)
	_build_status_panel()
	_build_hotbar()
	_build_inventory_panel()
	_build_crafting_panel()

	_menu_button = Button.new()
	_menu_button.text = "Main menu"
	_menu_button.position = Vector2(-150, 18)
	_menu_button.size = Vector2(130, 42)
	_menu_button.anchor_left = 1.0
	_menu_button.anchor_right = 1.0
	_menu_button.pressed.connect(_return_to_menu)
	_root.add_child(_menu_button)

	var crosshair := _make_label("+", 28, Color(1.0, 1.0, 1.0, 0.92))
	crosshair.set_anchors_preset(Control.PRESET_CENTER)
	crosshair.position = Vector2(-15, -22)
	crosshair.size = Vector2(30, 44)
	crosshair.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	crosshair.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_root.add_child(crosshair)

	_message_timer = Timer.new()
	_message_timer.one_shot = true
	_message_timer.timeout.connect(_restore_default_message)
	add_child(_message_timer)


func _build_status_panel() -> void:
	var panel := _make_panel(Vector2(18, 18), Vector2(470, 145))
	_root.add_child(panel)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 4)
	panel.add_child(content)
	content.add_child(_make_label("BERLIN / VOXEL SANDBOX", 18, Color(0.87, 0.93, 0.88)))
	_clock_label = _make_label("Day 1 · 08:00 · ×1", 14, Color(0.95, 0.81, 0.47))
	content.add_child(_clock_label)
	_weight_label = _make_label("Carry: 0 / 100 kg", 13, Color(0.72, 0.82, 0.78))
	content.add_child(_weight_label)
	_status_label = _make_label(_default_message, 13, Color(0.78, 0.91, 0.86))
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(_status_label)


func _build_hotbar() -> void:
	var panel := _make_panel(Vector2(-440, -144), Vector2(880, 128))
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	_root.add_child(panel)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 3)
	panel.add_child(content)
	var labels := HBoxContainer.new()
	labels.alignment = BoxContainer.ALIGNMENT_CENTER
	content.add_child(labels)
	_selection_label = _make_label("Selected: Concrete", 15, Color(0.93, 0.83, 0.48))
	_selection_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	labels.add_child(_selection_label)
	_tool_label = _make_label("Tool: Hands · Q cycle", 14, Color(0.75, 0.87, 0.82))
	_tool_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	labels.add_child(_tool_label)
	var hotbar := HBoxContainer.new()
	hotbar.alignment = BoxContainer.ALIGNMENT_CENTER
	hotbar.add_theme_constant_override("separation", 3)
	content.add_child(hotbar)
	for material_id in HOTBAR_MATERIALS:
		var button := Button.new()
		button.custom_minimum_size = Vector2(100, 42)
		button.toggle_mode = true
		button.pressed.connect(_on_hotbar_pressed.bind(int(material_id)))
		hotbar.add_child(button)
		_hotbar_buttons.append(button)
	var help_text := (
		"1–8 block · LMB mine · RMB place · I inventory · "
		+ "E craft · F vehicle · G nearby doorway · −/= time · P clock"
	)
	var help := _make_label(help_text, 11, Color(0.68, 0.75, 0.74))
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(help)


func _build_inventory_panel() -> void:
	_inventory_panel = _make_panel(Vector2(-360, 74), Vector2(340, 410))
	_inventory_panel.anchor_left = 1.0
	_inventory_panel.anchor_right = 1.0
	_inventory_panel.visible = false
	_root.add_child(_inventory_panel)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 6)
	_inventory_panel.add_child(content)
	content.add_child(_make_label("INVENTORY · select a slot", 17, Color(0.87, 0.93, 0.88)))
	_inventory_weight_label = _make_label("0 / 100 kg", 13, Color(0.93, 0.83, 0.48))
	content.add_child(_inventory_weight_label)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 330)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(scroll)
	_inventory_grid = GridContainer.new()
	_inventory_grid.columns = 4
	_inventory_grid.add_theme_constant_override("h_separation", 3)
	_inventory_grid.add_theme_constant_override("v_separation", 3)
	scroll.add_child(_inventory_grid)
	for slot_index in range(InventoryState.SLOT_COUNT):
		var button := Button.new()
		button.custom_minimum_size = Vector2(72, 48)
		button.pressed.connect(_on_inventory_slot_pressed.bind(slot_index))
		_inventory_grid.add_child(button)
		_inventory_buttons.append(button)


func _build_crafting_panel() -> void:
	_crafting_panel = _make_panel(Vector2(-245, -245), Vector2(490, 490))
	_crafting_panel.anchor_left = 0.5
	_crafting_panel.anchor_right = 0.5
	_crafting_panel.anchor_top = 0.5
	_crafting_panel.anchor_bottom = 0.5
	_crafting_panel.visible = false
	_root.add_child(_crafting_panel)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 7)
	_crafting_panel.add_child(content)
	content.add_child(_make_label("WORKBENCH · recipes", 19, Color(0.87, 0.93, 0.88)))
	var instruction := _make_label(
		"Choose a recipe. Missing items or capacity will not consume inputs.",
		12,
		Color(0.72, 0.82, 0.78)
	)
	instruction.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(instruction)
	_crafting_status_label = _make_label("Press E to close crafting.", 13, Color(0.93, 0.83, 0.48))
	content.add_child(_crafting_status_label)
	for recipe_id in RecipeBook.recipe_ids():
		var recipe := RecipeBook.definition(recipe_id)
		var button := Button.new()
		button.custom_minimum_size = Vector2(0, 58)
		button.text = (
			"%s\n%s" % [recipe["display_name"], _recipe_ingredients(recipe["ingredients"])]
		)
		button.pressed.connect(_on_recipe_pressed.bind(recipe_id))
		content.add_child(button)
	var close_button := Button.new()
	close_button.text = "Close"
	close_button.pressed.connect(_close_crafting_menu)
	content.add_child(close_button)


func _make_panel(position_value: Vector2, size_value: Vector2) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.position = position_value
	panel.size = size_value
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.025, 0.045, 0.05, 0.88)
	style.border_color = Color(0.28, 0.39, 0.37, 0.9)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.content_margin_left = 12
	style.content_margin_top = 10
	style.content_margin_right = 12
	style.content_margin_bottom = 10
	panel.add_theme_stylebox_override("panel", style)
	return panel


func _make_label(text_value: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text_value
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _recipe_ingredients(ingredients: Dictionary) -> String:
	var labels := PackedStringArray()
	for item_id in ingredients:
		labels.append("%d %s" % [int(ingredients[item_id]), ItemCatalog.display_name(str(item_id))])
	return "Requires: " + ", ".join(labels)


func _on_selection_changed(material_id: int, material_name: String) -> void:
	if _selection_label == null:
		return
	var item_id := ItemCatalog.item_for_material(material_id)
	var amount := inventory.count_item(item_id) if inventory != null else 0
	_selection_label.text = "Selected [%d]: %s ×%d" % [material_id, material_name, amount]
	_refresh_hotbar()


func _on_tool_changed(tool_id: String, tool_name: String) -> void:
	if _tool_label == null:
		return
	var profile := VoxelDamageModel.profile(tool_id)
	_tool_label.text = "Tool: %s · %.1f dmg · Q cycle" % [tool_name, float(profile["damage"])]


func _on_clock_changed(_hour: float, day: int, _time_scale: float, paused: bool) -> void:
	if _clock_label == null or world_clock == null:
		return
	var pause_text := " · paused" if paused else ""
	_clock_label.text = (
		"Day %d · %s · %s%s"
		% [
			day,
			world_clock.formatted_time(),
			world_clock.formatted_time_scale(),
			pause_text,
		]
	)


func _on_interaction_result(message: String, succeeded: bool) -> void:
	show_message(message, not succeeded)
	if _crafting_status_label != null and _crafting_panel.visible:
		_crafting_status_label.text = message
		_crafting_status_label.add_theme_color_override(
			"font_color", Color(0.78, 0.91, 0.86) if succeeded else Color(1.0, 0.48, 0.35)
		)


func _on_crafting_menu_changed(is_open: bool) -> void:
	_crafting_panel.visible = is_open
	if is_open:
		_crafting_status_label.text = "Workbench ready · ingredients are rechecked for every craft."
		_crafting_status_label.add_theme_color_override("font_color", Color(0.93, 0.83, 0.48))


func _on_recipe_pressed(recipe_id: String) -> void:
	if interactor != null:
		interactor.craft_recipe(str(recipe_id))


func _close_crafting_menu() -> void:
	if interactor != null:
		interactor.close_crafting_menu()
	else:
		_crafting_panel.visible = false


func _on_hotbar_pressed(material_id: int) -> void:
	if interactor != null:
		interactor.select_material(material_id)


func _on_inventory_slot_pressed(slot_index: int) -> void:
	if (
		inventory == null
		or interactor == null
		or slot_index < 0
		or slot_index >= inventory.slots.size()
	):
		return
	var item_id := str(inventory.slots[slot_index]["item_id"])
	if item_id.is_empty():
		return
	interactor.select_inventory_item(item_id)


func _refresh_inventory() -> void:
	if inventory == null:
		return
	var weight_text := (
		"%.1f / %.0f kg" % [inventory.total_weight_kg(), InventoryState.MAX_CARRY_WEIGHT_KG]
	)
	if _weight_label != null:
		_weight_label.text = "Carry: " + weight_text
	if _inventory_weight_label != null:
		_inventory_weight_label.text = weight_text
	_refresh_hotbar()
	for slot_index in range(mini(_inventory_buttons.size(), inventory.slots.size())):
		var button := _inventory_buttons[slot_index]
		var item_id := str(inventory.slots[slot_index]["item_id"])
		var amount := int(inventory.slots[slot_index]["amount"])
		button.disabled = item_id.is_empty()
		if item_id.is_empty():
			button.text = "%02d\n—" % [slot_index + 1]
		else:
			var item_name := ItemCatalog.display_name(item_id)
			item_name = item_name.substr(0, mini(10, item_name.length()))
			button.text = "%02d · %d\n%s" % [slot_index + 1, amount, item_name]
	_on_selection_changed(
		interactor.selected_material if interactor != null else 1,
		str(
			VoxelInteractor.MATERIAL_NAMES.get(
				interactor.selected_material if interactor != null else 1, "Unknown"
			)
		)
	)


func _refresh_hotbar() -> void:
	if _hotbar_buttons.is_empty():
		return
	for button_index in range(_hotbar_buttons.size()):
		var button := _hotbar_buttons[button_index]
		var material_id := int(HOTBAR_MATERIALS[button_index])
		var item_id := ItemCatalog.item_for_material(material_id)
		var material_name := str(VoxelInteractor.MATERIAL_NAMES.get(material_id, "Block"))
		var amount := inventory.count_item(item_id) if inventory != null else 0
		button.text = "%d %s\n×%d" % [button_index + 1, material_name, amount]
		button.button_pressed = interactor != null and interactor.selected_material == material_id


func _restore_default_message() -> void:
	show_message(_default_message, false)


func _return_to_menu() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	get_tree().change_scene_to_file("res://scenes/main.tscn")
