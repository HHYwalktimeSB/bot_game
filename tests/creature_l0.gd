extends SceneTree

const Scene = preload("res://exploration.tscn")
var slot := "user://m5_l0/%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
var demo
var a:
	get: return demo.wildlife.live.get(1)

func _initialize():
	call_deferred("run")

func open_scene() -> bool:
	demo = Scene.instantiate()
	demo.creature_count = 4
	demo.save_slot = slot
	root.add_child(demo)
	demo.set_process(false)

	return not demo.done and a != null

func run():
	var ok := open_scene() and verify()
	demo.free()
	print("M5 L0 save and restore ",ok)
	quit(0 if ok else 1)

func remote() -> bool:
	return demo.geo.spawn_player(Vector3(demo.home.x+256,0,demo.home.y))

func step(count: int) -> bool:
	for i in count:
		if not demo.wildlife.simulate(demo.geo.world): return false
	return true

func snapshot() -> Array:
	return [a.feet(),a.mode,a.goal,a.goal_y,a.source,a.remaining,a.reason,a.rng.state,
		a.sim_tick,a.offline,demo.wildlife.destination,a.trip.snapshot(),a.index,a.route]

func verify() -> bool:
	if not step(5): return false
	var local := snapshot()
	if demo.wildlife.checkpoint(true)!=OK or not step(20) or demo.wildlife.restore(true)!=OK or snapshot()!=local: return false
	if not remote() or not step(1) or not a.offline: return false
	var rest: Vector3 = a.feet()
	var count: int = a.loads
	if not step(350) or demo.wildlife.spatial.visited!=0 or a.feet()!=rest or a.loads!=count or not a.resident.is_empty(): return false
	if not FileAccess.file_exists(demo.stream.wildlife_file()): return false
	print("L0 idle and periodic save OK")
	demo.wildlife.beacon = true
	if not step(1) or a.source!=2 or a.trip.points.is_empty(): return false
	var robot_eta: int = a.trip.due
	if not step(15) or a.feet()==rest or a.trip.due!=robot_eta: return false
	demo.wildlife.beacon = false
	if not step(1) or a.trip.expires<=a.sim_tick: return false
	print("offscreen robot and sound memory OK")
	demo.wildlife.choose_house()
	if not step(1) or a.trip.times.is_empty(): return false
	if not check_closure(): return false
	var eta: int = a.trip.due
	var straight: float = rest.distance_to(demo.wildlife.destination)
	if eta-a.sim_tick <= straight*60./2.4: return false
	count = a.loads
	var skipped := 0
	for i in 2000:
		if not step(1) or not a.resident.is_empty() or a.loads!=count: return false
		if demo.wildlife.spatial.visited==0: skipped += 1
		if demo.wildlife.spatial.locations[1]!=demo.stream.cell_at(a.feet()): return false
		if a.elevation>.3 and a.elevation<1.5: break
	if skipped==0 or a.elevation<=.3 or a.elevation>=1.5: return false
	var saved := snapshot()
	if demo.wildlife.checkpoint(true)!=OK or not step(90): return false
	var future := snapshot()
	if demo.wildlife.restore(true)!=OK or snapshot()!=saved: return false
	demo.free()
	if not open_scene() or snapshot()!=saved or not remote(): return false
	if not step(90) or snapshot()!=future: return false
	if not step(eta-a.sim_tick) or not a.trip.holding or a.feet().distance_to(demo.wildlife.destination)>.01: return false
	print("mid-stair reload, replay and ETA OK ",eta)
	if not step(60) or not a.trip.holding: return false
	demo.wildlife.destination = Vector3.INF
	if not step(1) or a.mode!=a.Mode.SEARCH: return false
	if not step(241) or a.mode!=a.Mode.WANDER: return false
	var idle := snapshot()
	if not step(20) or a.feet()!=idle[0]: return false
	if demo.wildlife.restore(true)!=OK: return false
	var previous: int = a.trip.serial
	demo.wildlife.destination = rest
	if not step(1) or a.trip.serial<=previous or a.goal != Vector2(rest.x,rest.z): return false
	var new_eta: int = a.trip.due
	if not step(new_eta-a.sim_tick+1) or a.feet().distance_to(rest)>.05: return false
	if not step(maxi(1,eta-a.sim_tick+1)) or a.feet().distance_to(rest)>.05: return false
	print("replacement event and target memory OK")
	if demo.wildlife.restore(true)!=OK or not demo.geo.spawn_player(Vector3(demo.home.x,0,demo.home.y)): return false
	var before: Vector3 = a.feet()
	if not step(1) or a.offline or a.feet().distance_to(before)>.2: return false
	if demo.wildlife.checkpoint(true)!=OK: return false
	var active := snapshot()
	if not step(15) or demo.wildlife.restore(true)!=OK or snapshot()!=active: return false
	print("active stair restore OK")
	var broken := FileAccess.open(demo.stream.wildlife_file(true),FileAccess.WRITE)
	broken.store_var({"format":1,"id":1})
	broken.close()
	if demo.wildlife.restore(true)!=ERR_FILE_CORRUPT or snapshot()!=active: return false
	return true

func check_closure() -> bool:
	var stream = demo.stream
	var key := Vector3i(524288,7,1)
	var area := Rect2()
	for lot in stream.city_layout.generator.buildings(Rect2(a.position,Vector2.ZERO).grow(100.)):
		if not stream.housing.eligible(lot,stream.edits): continue
		var xf: Transform3D = stream.housing.District.house_transform(lot)
		if xf*Vector3(6,3.2,-6) != demo.wildlife.destination: continue
		var block: AABB = xf*AABB(Vector3(2.4,0,-.1),Vector3(1.2,3,.2))
		area = Rect2(block.position.x,block.position.z,block.size.x,block.size.z)
	if not area.has_area() or not step(20) or demo.wildlife.checkpoint(true)!=OK: return false
	var here: Vector3 = a.feet()
	var wall := {"footprint":area,"kind":"物流仓库","size":Vector3(area.size.x,3,area.size.y)}
	if not stream.stage_geometry(key,wall,stream.edits.version) or stream.commit_geometry()!=OK: return false
	if not step(1) or a.reason!="blocked" or a.feet()!=here: return false
	# A checkpoint made before the edit must not resurrect the old journey.
	if demo.wildlife.restore(true)!=OK or not step(1) or a.reason!="blocked": return false
	var count: int = a.loads
	if not step(180) or a.loads!=count or a.feet()!=here: return false
	if not stream.stage_geometry(key,{},stream.edits.version) or stream.commit_geometry()!=OK: return false
	if not step(1) or a.trip.points.is_empty(): return false
	print("door closure, revision change and reopening OK")
	return true
