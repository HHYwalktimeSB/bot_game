extends SceneTree

var failures := 0

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

func setup(p: Vector3, heavy: bool) -> TerrainSpace:
	var w := TerrainSpace.new()
	var bytes := FileAccess.get_file_as_bytes("res://bin/drive.wasm")
	check(w.add_program(1,bytes,Vector2.ZERO,false).is_empty(),"program")
	check(w.configure_robot(1,heavy),"body")
	check(w.spawn(p),"spawn")
	return w

func run_steps(w: TerrainSpace, n: int, cmd: Dictionary) -> void:
	var start: int = w.state().tick
	for i in n:
		if not w.advance_world(cmd):
			check(false,"rejected tick")
			return
	var row: Dictionary = w.snapshots()[0]
	check(row.tick==start+n and row.error.is_empty() and row.tick==w.state().tick,"atomic clock")

func _initialize() -> void:
	var w := setup(Vector3(-2,0,0),false)
	check(w.add_wall(2,Rect2(2,-2,1,4),0,3),"wall")
	run_steps(w,90,{"move":Vector2.RIGHT})
	check(absf(w.snapshots()[0].x-1.2)<.001 and absf(w.state().feet.x-.08)<.001,"push against wall "+str(w.state()))
	check(w.state().stamina==100,"walk cost")
	w = setup(Vector3(0,0,-3),true)
	w.radio(1,1000,1000)
	run_steps(w,100,{"pack":70})
	check(w.state().feet.z < -3.1,"heavy pushes overloaded walker")
	w = setup(Vector3(0,.65,0),true)
	w.radio(1,1000,1000)
	check(w.add_wall(2,Rect2(-2,-3,4,1),1.9,4),"bridge")
	run_steps(w,120,{"pack":10})
	check(w.state().load==85 and w.state().support==1,"rider "+str(w.state()))
	check(absf(w.state().feet.z+1.68)<.04,"headroom "+str(w.state()))
	run_steps(w,30,{"pack":15,"crouch":true})
	check(w.state().load==90 and w.state().feet.z < -2,"crouched transit")
	run_steps(w,1,{})
	check(w.state().height<1.1,"blocked stand")
	run_steps(w,90,{"crouch":true})
	var before: Vector3 = w.state().feet
	run_steps(w,1,{"jump":true})
	check(w.state().feet.z<before.z and w.state().load==0 and w.state().velocity_y>0,"jump inheritance")
	w = setup(Vector3(0,.65,1),true)
	w.radio(1,1000,-1000)
	run_steps(w,40,{})
	var rider: Vector3 = w.state().feet
	var pose: Dictionary = w.snapshots()[0]
	check(absf(pose.yaw)>.1 and rider.distance_to(Vector3(sin(pose.yaw),.65,cos(pose.yaw)))<.001,"turn offset")
	run_steps(w,1,{"jump":true})
	check(w.state().feet.distance_to(rider)>.098 and w.state().load==0,"turn jump")
	w = setup(Vector3(4,0,0),false)
	run_steps(w,15,{"move":Vector2.RIGHT,"pack":61,"jump":true})
	check(w.state().feet==Vector3(4,0,0),"overload")
	run_steps(w,20,{"move":Vector2.RIGHT,"sprint":true})
	check(w.state().feet.x>4 and w.state().stamina<100,"unload")
	var tile := PackedFloat64Array()
	tile.resize(289)
	check(w.add_tile(Vector2i(2,2),tile),"tile")
	var state := w.state()
	check(not w.advance_world({"jump":true}) and state==w.state() and w.snapshots()[0].tick==state.tick,"missing tile rollback")
	print("M3.5 failures ",failures)
	quit(int(failures>0))


