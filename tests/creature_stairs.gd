extends SceneTree

const TRIP := [
	Vector3(3,0,3),Vector3(3,0,-2.5),Vector3(1,0,-2.5),
	Vector3(1,1.6,-6.8),Vector3(2.5,1.6,-6.8),Vector3(2.5,3.2,-2.5),
	Vector3(4.1,3.2,-2.5),Vector3(4.1,3.2,-6),Vector3(6,3.2,-6)]

func _initialize():
	call_deferred("run")

func run():
	var scene = preload("res://house/creature.tscn").instantiate()
	root.add_child(scene)
	scene.set_physics_process(false)
	var ok: bool = scene.initialized and investigate(scene) and pursue(scene)
	scene.free()
	print("M5 stairs ",ok)
	quit(0 if ok else 1)

func investigate(scene) -> bool:
	var a = scene.animal
	if a.sees(Vector3(3,4.3,-2)): return false
	for target: Vector3 in [scene.UPSTAIRS,scene.entry]:
		scene.beacon = target
		# One shout upstairs, followed by a continuous beacon outside.
		scene.active = target == scene.entry
		scene.shout = not scene.active
		var landing := false
		var door := false
		var checked_floor := false
		for i in 800:
			var prev: Vector3 = a.feet()
			scene.simulate(target,false)
			var p: Vector3 = a.feet()
			if p.y == 0. and p.z < -1. and p.z > -2.:
				if a.sees(p+Vector3.UP*4.3): return false
				checked_floor = true
			if absf(p.y-prev.y) > .181 or Vector2(p.x-prev.x,p.z-prev.z).length() > .041: return false
			if absf(p.z)<.05 and absf(p.x-3)<.11: door = true
			if p.z < -6 and absf(p.y-1.6)<.01: landing = true
			if a.feet().distance_to(target)<=1.1 and a.sees(target+Vector3.UP*.67): break
		print("sound ",target," feet ",a.feet())
		if not checked_floor or not landing or not door or a.feet().distance_to(target)>1.11: return false
		if not scene.active:
			scene.simulate(target,false)
			if a.reason != "arrived": return false
	return true

func pursue(scene) -> bool:
	scene.active = false
	var a = scene.animal
	if not scene.space.spawn(scene.entry,scene.WALKER): return false
	for direction in [1,-1]:
		var steps_chasing := 0
		for j in range(1,TRIP.size()):
			var k:int = j if direction==1 else TRIP.size()-1-j
			var delta: Vector3 = TRIP[k]-TRIP[k-direction]
			var offset := Vector2(delta.x,delta.z)
			for i in roundi(offset.length()*20):
				if not scene.space.tick(offset.normalized()*3): return false
				scene.simulate(scene.space.state().feet,true)
				if a.mode == a.Mode.CHASE and a.elevation > .2 and a.elevation < 3.: steps_chasing += 1
		var player: Vector3 = scene.space.state().feet
		for i in 120: scene.simulate(player,true)
		print("chase ",player," feet ",a.feet()," stair ticks ",steps_chasing," mode ",a.mode)
		if steps_chasing < 60 or a.feet().distance_to(player) > .95 or a.mode != a.Mode.CHASE: return false
	return true
