extends SceneTree

# Compare the in-process API to the original CLI fixture, including instructions
# at which the debugger stops. No motion or Godot sensor sampling is involved.
func _initialize() -> void:
	var data = JSON.parse_string(FileAccess.get_file_as_string("res://build/motion.json"))
	var ok: bool = data != null and replay(data.drive, false) and replay(data.collection, true)
	print("VM tape match ", ok)
	quit(0 if ok else 1)

func replay(rows: Array, collect: bool) -> bool:
	var vm := RobotVM.new()
	var path := "res://bin/collect.wasm" if collect else "res://bin/drive.wasm"
	if rows.is_empty() or not vm.start(FileAccess.get_file_as_bytes(path), collect, not collect).is_empty():
		return false
	if not collect:
		var entry: Dictionary = JSON.parse_string(vm.request("debug inspect"))
		vm.request("debug resume %s run" % entry.stop.id)
	for row in rows:
		var expected: String = row[2]
		if expected == "pause":
			vm.request("debug pause")
		var cmd := "collect 0 0 " + str(row[1]) if collect else "tick %d %d" % row[1]
		var actual := vm.request(cmd)
		if actual == "debug_event":
			var state: Dictionary = JSON.parse_string(vm.request("debug inspect"))
			actual = state.stop.reason
			if actual == "step":
				var frame: Dictionary = state.stop.frames[0]
				vm.request("debug breakpoints 1 %d %d" % [frame.function, frame.instruction + 1])
			vm.request("debug resume %s %s" % [state.stop.id, "into" if actual == "pause" else "run"])
			if actual == "breakpoint":
				vm.request("debug breakpoints 0")
		if actual != expected:
			printerr("VM mismatch at tick %d, %s vs %s" % [row[0], actual, expected])
			return false
	return not collect or vm.request("collect 0 0 - - - - -") == "finished"
