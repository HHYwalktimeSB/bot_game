extends SceneTree

const District = preload("res://house/district.gd")
var district := District.new()

# Same horizontal query as Fleet::sample, with a configurable mounting datum.
func blocked(xf: Transform3D, start: Vector3, end: Vector3, radius: float, base: float) -> bool:
	var a := xf * start
	var d := xf.basis * (end - start)
	return not district.space.cast(Vector2(a.x,a.z), Vector2(d.x,d.z),
		radius, 0, base + .34, base + .35).is_empty()

func check(xf: Transform3D) -> bool:
	# The upper corridor has a partition where the living room is open.
	var a := Vector3(4,3.2,-3.3)
	var b := Vector3(6,3.2,-3.3)
	if blocked(xf,a,b,0,0) or not blocked(xf,a,b,0,(xf*a).y):
		push_error("Floor discrimination failed")
		return false
	var outside := Vector3(3,0,1)
	var inside := Vector3(3,0,-1)
	if blocked(xf,outside,inside,.32,0) or not blocked(xf,outside,inside,.55,0):
		push_error("Door clearance failed")
		return false
	# Check actual traversal independently of the horizontal range beam.
	var space := district.space
	for limit in [.12,.18]:
		if not space.spawn(xf * Vector3(1,0,-2.5), {"step_height":limit}):
			return false
		var v := xf.basis * Vector3(0,0,-3)
		for i in 86:
			if not space.tick(Vector2(v.x,v.z)):
				return false
		var feet: Vector3 = xf.affine_inverse() * space.state().feet
		if limit < .16:
			if feet.z < -3 or absf(feet.y) > .02:
				push_error("Low step limit: %s" % feet)
				return false
		elif feet.distance_to(Vector3(1,1.6,-6.8)) > .09:
			push_error("Landing: %s" % feet)
			return false
	return true

func _initialize():
	var ok := district.prepare(64) and district.plans.size() >= 64 and district.publish(64)
	var passed := 0
	if ok:
		for i in 64:
			if not check(district.transforms[i]):
				break
			passed += 1
	print("House device and navigation checks: ", passed, "/64")
	district.cam.free()
	district.label.free()
	district.free()
	quit(0 if passed == 64 else 1)
