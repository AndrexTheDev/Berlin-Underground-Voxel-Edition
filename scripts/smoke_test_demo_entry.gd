extends SceneTree

const DEMO_SMOKE_RUNNER = preload("res://scripts/smoke_test_demo.gd")


func _initialize() -> void:
	call_deferred("_run_smoke_test")


func _run_smoke_test() -> void:
	var smoke_runner = DEMO_SMOKE_RUNNER.new()
	if smoke_runner == null:
		push_error("Could not instantiate the demo smoke runner.")
		quit(1)
		return
	var connect_error: Error = smoke_runner.connect("finished", _on_smoke_finished)
	if connect_error != OK:
		push_error("Could not connect the demo smoke completion signal.")
		quit(1)
		return
	root.call_deferred("add_child", smoke_runner)


func _on_smoke_finished(exit_code: int) -> void:
	quit(exit_code)
