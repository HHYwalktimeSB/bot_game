extends SceneTree

func _initialize() -> void:
	var ok := verify_vm() and drive(false) and drive(true)
	print("Native VM and collision tests ", ok)
	quit(0 if ok else 1)

func verify_vm() -> bool:
	var vm := RobotVM.new()
	if vm.start(PackedByteArray([1]), false, false).is_empty():
		return false
	if not vm.start(FileAccess.get_file_as_bytes("res://bin/drive.wasm"), false, true).is_empty():
		return false
	var entry: Dictionary = JSON.parse_string(vm.request("debug inspect"))
	if entry.stop.reason != "entry":
		return false
	vm.request("debug resume %s run" % entry.stop.id)
	for i in 60:
		vm.request("tick 1000 1000")
	vm.request("debug pause")
	if vm.request("tick 0 0") != "debug_event":
		return false
	var paused: Dictionary = JSON.parse_string(vm.request("debug inspect"))
	if paused.stop.reason != "pause":
		return false
	vm.request("debug resume %s into" % paused.stop.id)
	if vm.request("tick 0 0") != "debug_event":
		return false
	var stepped: Dictionary = JSON.parse_string(vm.request("debug inspect"))
	if stepped.stop.reason != "step":
		return false
	var frame: Dictionary = stepped.stop.frames[0]
	vm.request("debug breakpoints 1 %d %d" % [frame.function, frame.instruction + 1])
	vm.request("debug resume %s run" % stepped.stop.id)
	if vm.request("tick 0 0") != "debug_event":
		return false
	var stopped: Dictionary = JSON.parse_string(vm.request("debug inspect"))
	return stopped.stop.reason == "breakpoint"

func drive(push: bool) -> bool:
	var world := FlatMotion.new()
	var vm := RobotVM.new()
	if not vm.start(FileAccess.get_file_as_bytes("res://bin/drive.wasm"), false, false).is_empty():
		return false
	world.configure_push(push)
	world.add_robot(2, Vector2(0, -2), 1)
	world.add_wall(3, Rect2(-2, -4.1, 4, 0.1))
	for i in 300:
		var rpm := vm.request("tick 1000 1000").split(" ")
		world.command(float(rpm[0]), float(rpm[1]))
		world.advance()
	var hit := world.cast(Vector2.ZERO, Vector2(0, -10), 0, 1)
	return hit.get("id") == 2 and world.nearby(Vector2.ZERO, 5, 1) == PackedInt64Array([2, 3]) \
		and is_equal_approx(world.z, -1.6 if push else -0.4) \
		and is_equal_approx(world.position_of(2).y, -3.2 if push else -2.0)

