extends SceneTree

const Stream = preload("res://chunk_physics.gd")
const Production = preload("res://production.gd")
var failures := 0
var slot := "res://build/production_%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
var cell := Vector2i(62,62)

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	call_deferred("run")

func world() -> Stream:
	var m := Stream.new()
	root.add_child(m)
	check(m.configure_world(42,slot),"world")
	return m

func run() -> void:
	var m := world()
	var source := Node3D.new()
	root.add_child(source)
	m.production.install(cell)
	m.track(source,"player")
	for i in 12:
		await physics_frame
	check(m.available(cell),"loaded")
	m.production.tick(1,600)
	m.production.tick(1,600)
	await physics_frame
	await physics_frame
	var p := m.production
	check(p.stations[cell].parts==1 and p.stations[cell].energy==90*3600,"daylight and duplicate tick")
	m.untrack(source)
	m.refresh(10000000)
	m.refresh(10000066)
	check(m.active.is_empty() and m.floors.is_empty(),"unloaded")
	var reference := Production.new()
	var path := slot.path_join("reference")
	DirAccess.make_dir_recursive_absolute(path)
	check(reference.setup(path),"reference")
	reference.install(cell)
	for i in 86400:
		# Synthetic one-second steps without disk I/O in the reference.
		reference.seconds += 1
		reference.settle(cell)
	p.advance(86400-600)
	check(p.stations[cell].parts==1 and m.active.is_empty(),"lazy")
	m.free()
	m = world()
	p = m.production
	check(p.seconds==reference.seconds,"saved time")
	var expected := reference.inspect(cell)
	check(p.inspect(cell)==expected and m.active.is_empty(),"remote check without physics")
	check(p.inspect(cell)==expected,"idempotent")
	print("24h continuous vs remote: ",expected)
	m.track(source,"robot")
	m.refresh(1)
	check(p.inspect(cell)==expected,"reloaded")
	p.advance(86400*30)
	var full := p.inspect(cell)
	check(full.parts==80 and full.ore==20 and full.energy==600*3600,"storage cap")
	check(p.service(cell)==OK,"service")
	p.advance(599)
	check(p.inspect(cell).parts==0,"no backlog")
	p.advance(1)
	check(p.inspect(cell).parts==1,"resume")
	m.free()
	m = world()
	p = m.production
	check(p.inspect(cell).parts==1 and p.inspect(cell).collected==80,"restart accounting")
	p.stations[cell].ore=1
	p.advance(1800)
	check(p.inspect(cell).ore==0 and p.inspect(cell).parts==2,"input depletion")
	p.advance(86400)
	check(p.inspect(cell).parts==2,"no ore")
	var night := Vector2i(0,0)
	p.install(night)
	p.stations[night].ore=0
	p.advance(12*3600)
	p.settle(night)
	p.stations[night].energy=0
	p.stations[night].ore=10
	p.advance(9*3600)
	check(p.inspect(night).parts==0 and p.inspect(night).energy==0,"night")
	p.advance(3600)
	check(p.inspect(night).parts>0,"sunrise")
	m.free()
	var demo = preload("res://legacy_stream.tscn").instantiate()
	demo.save_slot = slot.path_join("demo")
	root.add_child(demo)
	for i in 15:
		await physics_frame
	var clock = demo.stream.production
	check(clock.seconds > 28800,"scheduler advances")
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_T
	demo._unhandled_key_input(event)
	await physics_frame
	await physics_frame
	check(clock.stations[demo.home_cell].parts == 6,"fast forward")
	event.keycode = KEY_R
	demo._unhandled_key_input(event)
	check(clock.inspect(demo.home_cell).get("collected",0) == 6,"local pickup")
	demo.free()
	print("Production failures: ", failures)
	quit(int(failures!=0))

