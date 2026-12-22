extends SceneTree

const TRIP := [
	Vector3(3,0,1),Vector3(3,0,-2.5),Vector3(1,0,-2.5),
	Vector3(1,1.6,-6.8),Vector3(2.5,1.6,-6.8),Vector3(2.5,3.2,-2.5),
	Vector3(4.1,3.2,-2.5),Vector3(4.1,3.2,-6),Vector3(6,3.2,-6)]

func _initialize():
	call_deferred("run")

func run():
	var scene = preload("res://house/creature_district.tscn").instantiate()
	root.add_child(scene)
	scene.set_physics_process(false)
	var ok: bool = scene.transforms.size() == 64 and investigate(scene) and pursue(scene,0,2) and street_sound(scene)
	scene.free()
	print("M5 district ",ok)
	quit(0 if ok else 1)

func investigate(scene) -> bool:
	var a = scene.animal
	for i in scene.transforms.size():
		scene.select_house(i)
		a.plan(scene.beacon)
		if a.route.is_empty():
			print("unreachable ",i)
			return false
	var visits := [0,1,2,3,0]
	if "--all" in OS.get_cmdline_user_args():
		visits = range(scene.transforms.size())
		visits.append(0)
	for i in visits:
		scene.select_house(i)
		var street := false
		var landing := false
		for t in 14000:
			var old: Vector3 = a.feet()
			scene.simulate(scene.entry,false)
			var p: Vector3 = a.feet()
			if absf(p.y-old.y)>.181 or Vector2(p.x-old.x,p.z-old.z).length()>.041: return false
			if a.building(p)<0: street = true
			if a.building(p)==i and absf(p.y-1.6)<.01: landing = true
			if p.distance_to(scene.beacon)<1.11: break
		print("beacon ",i," ",a.feet())
		if not street or not landing or a.feet().distance_to(scene.beacon)>1.11:
			print("failed ",a.mode," ",a.index,"/",a.route.size()," goal ",scene.beacon," distance ",a.feet().distance_to(scene.beacon))
			return false
	return true

func pursue(scene,first:int,last:int) -> bool:
	var a = scene.animal
	var src: Transform3D = scene.transforms[first]
	var dst: Transform3D = scene.transforms[last]
	scene.active = false
	if not scene.space.spawn(src*TRIP[-1],scene.WALKER): return false
	var course := PackedVector3Array()
	for i in range(TRIP.size()-2,-1,-1): course.append(src*TRIP[i])
	course.append_array(a.outside(src*TRIP[0],dst*TRIP[0]))
	for point in TRIP: course.append(dst*point)
	var chased := {}
	for goal in course:
		for i in 2500:
			var feet: Vector3 = scene.space.state().feet
			var d := Vector2(goal.x-feet.x,goal.z-feet.z)
			if d.length()<.005: break
			if not scene.space.tick((d*60.).limit_length(3.)): return false
			scene.simulate(scene.space.state().feet,true)
			if a.mode==a.Mode.CHASE: chased[a.building(a.feet())] = true
		if scene.space.state().feet.distance_to(goal)>.19:
			print("player stuck ",scene.space.state().feet," goal ",goal)
			return false
		if goal == course[-1]: print("chase end ",a.feet())
	for i in 120: scene.simulate(scene.space.state().feet,true)
	return chased.has_all([first,-1,last]) and a.mode==a.Mode.CHASE and a.feet().distance_to(dst*TRIP[-1])<.9

func street_sound(scene) -> bool:
	var a = scene.animal
	scene.select_house(2)
	scene.select_street()
	for i in 3000:
		scene.simulate(scene.entry,false)
		if a.feet().distance_to(scene.beacon) <= 1.1:
			print("street ",a.feet())
			return a.building(a.feet()) == -1 and a.mode == a.Mode.INVESTIGATE
	return false
