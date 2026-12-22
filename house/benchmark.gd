extends SceneTree
const District = preload("res://house/district.gd")
const ROUTE = [
	Vector3(3,0,2),Vector3(3,0,-2.5),Vector3(1,0,-2.5),
	Vector3(1,1.6,-6.8),Vector3(2.5,1.6,-6.8),Vector3(2.5,3.2,-2.5),
	Vector3(4.1,3.2,-2.5),Vector3(4.1,3.2,-6),Vector3(6,3.2,-6)]
var times := PackedInt64Array()
var district := District.new()

func trip(index:int) -> bool:
	var space := district.space
	var xf:Transform3D = district.transforms[index]
	if not space.spawn(xf*ROUTE[0],district.WALKER):
		push_error("Spawn failed at %d"%index)
		return false
	for direction in [1,-1]:
		for j in range(1,ROUTE.size()):
			var k:int = j if direction==1 else ROUTE.size()-1-j
			var delta:Vector3 = xf.basis*(ROUTE[k]-ROUTE[k-direction])
			var offset := Vector2(delta.x,delta.z)
			var steps := roundi(offset.length()*20)
			var velocity := offset.normalized()*3
			for i in steps:
				var t := Time.get_ticks_usec()
				var ok := space.tick(velocity)
				times.append(Time.get_ticks_usec()-t)
				if not ok:
					return false
			var feet:Vector3 = space.state().feet
			if feet.distance_to(xf*ROUTE[k])>.09:
				push_error("House %d waypoint %d got %s expected %s"%[index,k,xf.affine_inverse()*feet,ROUTE[k]])
				return false
	return true

func run() -> bool:
	var start := Time.get_ticks_usec()
	if not district.prepare(256):
		return false
	print("seed=",district.seed_value," city=",district.city_id," lots=",district.plans.size()," preparation_us=",Time.get_ticks_usec()-start)
	for count in [1,16,64,256]:
		if count > district.plans.size():
			return false
		district.space = TerrainSpace.new()
		district.publication.clear()
		var begin := Time.get_ticks_usec()
		if not district.publish(count):
			return false
		var elapsed := Time.get_ticks_usec()-begin
		var space := district.space
		var stats := space.cache_stats()
		# Verify a cache unload and republish before timing.
		var cell:Vector2i = district.publication.keys()[0]
		if not space.release_cell(cell,true) or not space.publish_cell(cell,district.publication[cell]) or space.cache_stats().objects != stats.objects:
			return false
		if not trip(0):
			return false
		times.clear()
		for i in 64:
			if not trip((i*37)%count):
				return false
		times.sort()
		var total := 0
		for t in times:
			total += t
		print("houses=%d cells=%d parts=%d cache_bytes=%d publish_ms=%.2f ticks=%d mean_us=%.3f p95_us=%d p99_us=%d max_us=%d" % [count,stats.cells,stats.objects,stats.bytes,elapsed*.001,times.size(),float(total)/times.size(),times[int(times.size()*.95)],times[int(times.size()*.99)],times[-1]])
	return true

func _initialize():
	var ok := run()
	district.cam.free()
	district.label.free()
	district.free()
	quit(0 if ok else 1)


