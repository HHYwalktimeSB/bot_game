extends SceneTree

const Animal = preload("res://creature.gd")

func _initialize() -> void:
	create_timer(5.).timeout.connect(func(): quit(1))
	call_deferred("run")

func run() -> void:
	assert(check_replan())
	var a := Animal.new(Vector2.ZERO,42)
	var free := func(_p, _d): return true
	var player := Vector2(3,0)
	var one := {"id":1,"point":Vector2(6,0),"radius":12.}
	var two := {"id":2,"point":Vector2(6,0),"radius":13.}
	a.tick(player,false,[one],free)
	assert(a.mode == Animal.Mode.INVESTIGATE and a.position.x > 0)
	a.tick(player,false,[two,one],free)
	assert(a.source == 1)
	two.radius = 16.
	a.tick(player,false,[one,two],free)
	assert(a.source == 2)
	two.point = Vector2(5,2)
	a.tick(player,false,[two],free)
	assert(a.goal == two.point)
	a.tick(player,true,[two],free)
	assert(a.mode == Animal.Mode.CHASE)
	a.tick(Vector2.ZERO,false,[],free)
	assert(a.goal == player)
	for i in 120: a.tick(Vector2.ZERO,false,[],free)
	assert(a.mode == Animal.Mode.SEARCH)
	for i in 240: a.tick(Vector2.ZERO,false,[],free)
	assert(a.mode == Animal.Mode.WANDER)
	var demo = preload("res://creature_demo.tscn").instantiate()
	# Exercise the flat steering adapter and manually inserted walls.
	demo.residential = false
	demo.visuals = true
	demo.save_slot = "user://m5_tests/%d" % OS.get_process_id()
	root.add_child(demo)
	demo.set_process(false)
	assert(not demo.done)
	demo.beacon = true
	for i in 60: demo._process(1./60)
	assert(demo.step > 0 and demo.animal.source == 2)
	demo.beacon = false
	demo.animal.position = demo.home + Vector2(3,0)
	demo.after_world_step()
	assert(demo.animal.mode == Animal.Mode.CHASE)
	assert(demo.geo.world.add_wall(9000001,Rect2(demo.home+Vector2(1,-2),Vector2(.3,4)),0,3))
	assert(not demo.clear_path(demo.home+Vector2(2,0),Vector2.LEFT))
	var detour := 0.
	for i in 160:
		var before: Vector2 = demo.animal.position
		demo.after_world_step()
		assert(demo.clear_path(before,demo.animal.position-before))
		detour = maxf(detour,absf(demo.animal.position.y-demo.home.y))
	assert(detour >= 2.39 and demo.animal.mode == Animal.Mode.CHASE)
	assert(demo.animal.position.distance_to(demo.home) < .9)
	# A single shout across a building-sized footprint. No visual updates.
	var start: Vector2 = demo.home + Vector2(9,0)
	assert(demo.geo.world.add_wall(9000002,Rect2(demo.home+Vector2(4,-3),Vector2(3,6)),0,5))
	var listener := Animal.new(start,42)
	demo.animal = listener
	listener.approach = demo.clear_approach
	var shout := {"id":0,"point":demo.home,"radius":24.}
	detour = 0.
	for i in 599:
		var old := listener.position
		listener.tick(demo.home,false,[shout] if i == 0 else [],demo.clear_path)
		assert(demo.clear_path(old,listener.position-old))
		detour = maxf(detour,absf(listener.position.y-demo.home.y))
		if listener.mode == Animal.Mode.SEARCH: break
	assert(detour >= 3.39 and listener.reason == "arrived")
	assert(listener.position.distance_to(demo.home) <= 1.1)
	print("M5 PASS")
	demo.free()
	quit()

func check_replan() -> bool:
	var a := Animal.new(Vector2.ZERO,42)
	var goal := Vector2(8,0)
	var sound := {"id":1,"point":goal,"radius":20.}
	var walls := [Rect2(3,-2,1,4)]
	var clear := func(p: Vector2, d: Vector2):
		for wall: Rect2 in walls:
			var r := wall.grow(.4)
			var box := AABB(Vector3(r.position.x,-1,r.position.y),Vector3(r.size.x,2,r.size.y))
			if box.intersects_segment(Vector3(p.x,0,p.y),Vector3(p.x+d.x,0,p.y+d.y)) != null: return false
		return true
	var side := 0.
	for i in 599:
		var before := a.position
		a.tick(goal,false,[sound] if i == 0 else [],clear)
		assert(clear.call(before,a.position-before))
		if side == 0 and absf(a.position.y) > .5:
			side = signf(a.position.y)
			walls.append(Rect2(3,2 if side > 0 else -12,1,10))
		if a.mode == Animal.Mode.SEARCH: break
	if side == 0 or a.reason != "arrived": return false
	var trapped := Animal.new(Vector2.ZERO,42)
	var blocked := func(_p,_d): return false
	for i in 601:
		trapped.tick(goal,false,[sound] if i == 0 else [],blocked)
	return trapped.position == Vector2.ZERO and trapped.reason == "timeout"
