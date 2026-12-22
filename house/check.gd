extends SceneTree
const P = preload("res://house/panels.gd")
const T = preload("res://house/template.gd")

func _initialize():
	var walls := T.layout(false)
	var nodes := P.solve(walls)
	assert(nodes.size()==10)
	var expected := [8200,8200,7800,7800,1950,1850,3850,4450]
	for i in 8:
		assert(walls[i].b-walls[i].a==expected[i])
	var area := 0
	for r in P.split(Rect2i(0,0,8000,3000),walls[0].holes):
		area += r.get_area()
	assert(area==19000000)
	var cross := [P.wall(0,2000,3000,7000,200),P.wall(1,5000,500,3500,100)]
	assert(P.solve(cross)[Vector2i(5000,2000)]==15)
	assert(cross[1].cuts==[Rect2i(1900,0,200,3000)])
	call_deferred("walk")

func walk():
	var house = load("res://house/preview.tscn").instantiate()
	root.add_child(house)
	var space:TerrainSpace = house.space
	print("TerrainSpace shapes: ",house.shape_count)
	if not space.spawn(Vector3(3,0,2),house.WALKER):
		quit(1)
		return
	var path := [Vector3(3,0,2),Vector3(3,0,-2.5),Vector3(1,0,-2.5),Vector3(1,1.6,-6.8),Vector3(2.5,1.6,-6.8),Vector3(2.5,3.2,-2.5),Vector3(4.1,3.2,-2),Vector3(4.1,3.2,-6),Vector3(6,3.2,-6)]
	var back := path.duplicate()
	back.reverse()
	for goal in path+back:
		for i in 180:
			var d:Vector3 = goal-space.state().feet
			var v := Vector2(d.x,d.z)
			if v.length() < .025:
				break
			if not space.tick(v.normalized()*3):
				quit(1)
				return
		for i in 20:
			space.tick(Vector2.ZERO)
		var state := space.state()
		print(goal," => ",state.feet," support ",state.support)
		if state.feet.distance_to(goal)>.07 or state.support<=0:
			quit(1)
			return
	for height in [0.0,3.2]:
		if not space.spawn(Vector3(6,height,-2),house.WALKER):
			quit(1)
			return
		for i in 90:
			space.tick(Vector2(3,0))
		var end:Vector3 = space.state().feet
		print("East wall ",end)
		if absf(end.x-7.58)>.01 or absf(end.y-height)>.01:
			quit(1)
			return
	if not space.spawn(Vector3(3,0,2),{"radius":.8,"height":.65,"step_height":.18}):
		quit(1)
		return
	for i in 90:
		space.tick(Vector2(0,-3))
	print("Wide walker at door ",space.state().feet)
	if space.state().feet.z < .70 or space.state().feet.z > .80:
		quit(1)
		return
	if not space.spawn(Vector3(6,0,-2),{"jump":8.0}) or not space.jump():
		quit(1)
		return
	var peak := 0.0
	for i in 90:
		space.tick(Vector2.ZERO)
		peak = maxf(peak,space.state().feet.y)
	print("Jump below slab peak ",peak)
	if absf(peak-1.25)>.001 or absf(space.state().feet.y)>.001:
		quit(1)
		return
	print("House traversal passed")
	quit()

