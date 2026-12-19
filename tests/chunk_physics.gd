extends SceneTree

const Stream = preload("res://chunk_physics.gd")
var failures := 0
var slot := "res://build/test_chunks_%d" % Time.get_ticks_usec()

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

func create_world() -> Stream:
	var m := Stream.new()
	root.add_child(m)
	check(m.configure_world(42, slot), "configure")
	return m

func run() -> void:
	Engine.max_fps = 0
	for role in ["player","robot"]:
		await sustained(role)
		await drive(role, Vector3.RIGHT)
		await drive(role, Vector3(-1,0,-1))
	var m := create_world()
	var source := Node3D.new()
	root.add_child(source)
	m.track(source,"robot")
	m.refresh(0)
	var cell := m.cell_at(Vector3.ZERO)
	check(m.save_state(cell, {"ore": 7}) == OK, "first write")
	var state := {"ore": 3, "crate": Vector3(1,2,3)}
	check(m.save_state(cell, state) == OK, "overwrite")
	m.untrack(source)
	m.refresh(1)
	m.refresh(66)
	check(m.active.is_empty(), "unload")
	m.track(source,"robot")
	m.refresh(67)
	check(m.active[cell].data.state == state, "reload")
	m.free()
	m = create_world()
	m.track(source,"player")
	m.refresh(0)
	check(m.active[cell].data.state == state, "fresh world")
	print("Physics and persistence failures: ", failures)
	quit(int(failures != 0))

func drive(role: String, direction: Vector3) -> void:
	var m := create_world()
	var b := CharacterBody3D.new()
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3.ONE
	col.shape = shape
	b.add_child(col)
	root.add_child(b)
	b.position.y = 1
	m.track(b, role)
	for i in 30:
		await physics_frame
		m.advance(b, Vector3.DOWN * 6, 1.0/60, 0.5)
	check(absf(b.position.y-0.5)<0.005, "ground contact")
	var ring := 3 if role == "player" else 1
	var stop := ring*64 + 31.49
	m.delay_ticks = 20
	var motion := direction * 24000 + Vector3.DOWN * 6
	for i in 18:
		await physics_frame
		var moved := m.advance(b, motion, 1.0/60, 0.5)
		check(not moved and absf(absf(b.position.x)-stop)<0.005 and b.position.y>0.495, "unsafe " + str(b.position))
	print(role, " held ", b.position, " waiting ", m.pending.size())
	for i in 20:
		await physics_frame
		m.advance(b, motion, 1.0/60, 0.5)
		if absf(b.position.x) > stop+1:
			break
	check(absf(b.position.x)>stop+1 and b.position.y>0.495, "resume")
	check(m.available(m.cell_at(b.position)), "destination collision")
	m.untrack(b)
	m.refresh(100000000)
	m.refresh(100000066)
	check(m.floors.is_empty() and m.pending.is_empty(), "release collision")
	b.free()
	m.free()
	await physics_frame

func sustained(role: String) -> void:
	var m := create_world()
	var b := CharacterBody3D.new()
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3.ONE
	col.shape = shape
	b.add_child(col)
	root.add_child(b)
	b.position.y = 0.5
	m.track(b, role)
	for i in 15:
		await physics_frame
	m.delay_ticks = 150
	var held := 0
	var resumed := false
	for i in 260:
		await physics_frame
		var ok := m.advance(b, Vector3(240,-1,0), 1.0/60, 0.5)
		if not ok:
			held += 1
		elif held > 0:
			resumed = true
		for offset in [-0.5,0.5]:
			check(m.available(m.cell_at(b.position+Vector3.RIGHT*offset)), "footprint unloaded")
		check(absf(b.position.y-0.5)<0.005, "fell through seam")
	print(role, " at 240 m/s: held ticks ",held,", x ",b.position.x)
	check(held > 0 and resumed and b.position.x > 300, "continuous recovery")
	b.free()
	m.free()
	await physics_frame
