extends SceneTree

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var demo = preload("res://streaming_demo.tscn").instantiate()
	demo.save_slot = "res://build/clock_%d" % OS.get_process_id()
	root.add_child(demo)
	demo.set_process(false)
	if demo.done or demo.host or demo.functional or demo.automated:
		quit(1)
		return
	var start: float = demo.stream.production.seconds
	demo.edges.jump = true
	demo._process(4.0/60)
	var state: Dictionary = demo.geo.world.state()
	var ok: bool = demo.edges.is_empty() and state.tick==4 and state.velocity_y>0
	demo.terminal = true
	demo._process(1.0/6)
	ok = ok and demo.geo.world.state().tick==5 and demo.geo.world.snapshots()[0].tick==5
	ok = ok and is_equal_approx(demo.stream.production.seconds-start,5.0/60)
	demo.free()
	print("M3.5 demo clock ",ok)
	quit(int(not ok))

