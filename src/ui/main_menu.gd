extends Control

const DEMO_SMOKE_RUNNER = preload("res://scripts/smoke_test_demo.gd")
const EXPORT_SMOKE_ARGUMENT := "--buvx-export-smoke"

var _file_dialog: FileDialog

@onready var start_button: Button = get_node(
	"CenterContainer/PanelContainer/MarginContainer/VBoxContainer/StartButton"
)
@onready var open_button: Button = get_node(
	"CenterContainer/PanelContainer/MarginContainer/VBoxContainer/OpenWorldButton"
)
@onready var quit_button: Button = get_node(
	"CenterContainer/PanelContainer/MarginContainer/VBoxContainer/QuitButton"
)
@onready var status_label: Label = get_node(
	"CenterContainer/PanelContainer/MarginContainer/VBoxContainer/StatusLabel"
)


func _ready() -> void:
	if EXPORT_SMOKE_ARGUMENT in OS.get_cmdline_user_args():
		_run_export_smoke()
		return
	InputActions.ensure_defaults()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	start_button.pressed.connect(_start_demo_world)
	open_button.pressed.connect(_open_imported_world)
	quit_button.pressed.connect(_quit_game)
	_file_dialog = FileDialog.new()
	_file_dialog.title = "Choose a BUVX world index"
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.filters = PackedStringArray(["*.json ; BUVX world index"])
	_file_dialog.current_dir = ProjectSettings.globalize_path("res://data/generated")
	_file_dialog.file_selected.connect(_launch_world)
	add_child(_file_dialog)


func _run_export_smoke() -> void:
	print("Exported demo smoke mode selected.")
	var smoke_runner = DEMO_SMOKE_RUNNER.new()
	if smoke_runner == null:
		push_error("Could not instantiate the exported demo smoke runner.")
		get_tree().quit(1)
		return
	var connect_error: Error = smoke_runner.connect("finished", _on_export_smoke_finished)
	if connect_error != OK:
		push_error("Could not connect the exported demo smoke completion signal.")
		get_tree().quit(1)
		return
	get_tree().root.call_deferred("add_child", smoke_runner)


func _on_export_smoke_finished(exit_code: int) -> void:
	get_tree().quit(exit_code)


func _start_demo_world() -> void:
	_launch_world(WorldLaunchConfig.DEMO_INDEX_PATH)


func _open_imported_world() -> void:
	_file_dialog.popup_centered_ratio(0.85)


func _launch_world(index_path: String) -> void:
	start_button.disabled = true
	open_button.disabled = true
	status_label.text = "Loading world index…"
	WorldLaunchConfig.next_index_path = index_path
	var error := get_tree().change_scene_to_file("res://scenes/world.tscn")
	if error != OK:
		WorldLaunchConfig.next_index_path = WorldLaunchConfig.DEMO_INDEX_PATH
		start_button.disabled = false
		open_button.disabled = false
		status_label.text = "Could not open the world scene (error %d)." % error


func _quit_game() -> void:
	get_tree().quit()
