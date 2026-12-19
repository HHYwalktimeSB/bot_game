extends SceneTree
func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var yard := preload("res://test_yard.tscn").instantiate()
	root.add_child(yard)
	var robot := yard.get_node("Robot")
	var runtime := yard.get_node("Runtime")
	robot.run_collection(1)
	var session: TerrainSpace = runtime.space
	var replacement := robot.duplicate()
	while runtime.state.tick < 400:
		await physics_frame
	robot.free()
	for view in runtime.views.values():
		view.free()
	while runtime.state.tick < 750:
		await physics_frame
	if runtime.state.grip != 2 or runtime.space != session:
		quit(1)
		return
	runtime.rebuild_views()
	yard.add_child(replacement)
	while not runtime.state.finished and runtime.state.tick < 1600:
		await physics_frame
	var ok: bool = runtime.space == session and runtime.state.delivered == 1 and runtime.state.tick == 1394
	print("View replacement ",ok," tick ",runtime.state.tick)
	quit(0 if ok else 1)
