extends SceneTree

var m := preload("res://chunk_manager.gd").new()
var failures := 0

func check(ok: bool, title: String) -> void:
	if not ok:
		push_error(title)
		failures += 1

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	root.add_child(m)
	m.set_process(false)
	check(m.configure(42), "configuration")
	var center := Vector2i(62,62)
	check(m.cell_at(Vector3.ZERO) == center and m.width == 125, "center")
	check(m.cell_at(Vector3(-4000,0,-4000)) == Vector2i.ZERO, "minimum")
	check(m.cell_at(Vector3(4000,0,0)) == Vector2i(-1,-1), "exclusive maximum")
	check(m.cell_at(Vector3(-32.01,0,0)) == center + Vector2i.LEFT, "negative boundary")
	var data := m.generate_cell(center)
	check(data.region == Vector2i(7,7), "region")
	var w := preload("res://world_layout.gd").generate(42)
	for edge in w.roads:
		var mid: Vector2 = (w.links[edge][0] + w.links[edge][1]) / 2
		check(edge in m.generate_cell(m.cell_at(Vector3(mid.x,0,mid.y))).roads, "road crossing")
	var player := Node3D.new()
	root.add_child(player)
	m.track(player, "player")
	m.refresh(0)
	var counts := [0,0,0,0,0]
	for entry in m.active.values():
		counts[entry.level] += 1
	check(counts == [0,40,32,24,25], "player rings")
	var robots := []
	for i in 3:
		var robot := Node3D.new()
		root.add_child(robot)
		robots.append(robot)
		m.track(robot,"robot")
	m.refresh(1)
	check(m.active.size() == 121 and m.active[center+Vector2i.RIGHT].level == 4, "overlap")
	for i in 3:
		robots[i].position = [Vector3.LEFT,Vector3.RIGHT,Vector3.FORWARD][i] * 3000
	m.refresh(2)
	check(m.active.size() == 121+3*49, "separated")
	for robot in robots:
		check(m.active[m.cell_at(robot.position)].level == 4, "remote strong")
		robot.position = Vector3.ZERO
	m.refresh(3)
	m.refresh(68)
	check(m.active.size() == 121, "reunited")
	player.free()
	m.refresh(69)
	var neighbor := center + Vector2i.RIGHT
	m.refresh(73.99)
	check(m.active[neighbor].level == 4, "hold")
	m.refresh(74)
	check(m.active[neighbor].level == 3 and m.active[center].level == 4, "robot takes over")
	for robot in robots:
		m.untrack(robot)
	m.refresh(75)
	m.refresh(95)
	check(m.active[center].level == 1, "data only")
	m.track(robots[0],"robot")
	m.refresh(96)
	check(m.active[center].level == 4, "cancel unloading")
	robots[0].position = Vector3(-4000,0,-4000)
	m.refresh(97)
	m.refresh(162)
	check(m.active.size() == 16 and not m.active.has(center), "corner clipping")
	robots[0].position = Vector3.ZERO
	m.refresh(163)
	check(m.active[center].data == data, "regeneration")
	robots[0].free()
	m.refresh(164)
	m.refresh(229)
	check(m.active.is_empty() and m.sources.is_empty(), "full release")
	print("Chunk tests: ", failures, " failures")
	quit(int(failures != 0))
