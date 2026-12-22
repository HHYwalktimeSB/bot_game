extends "res://creature.gd"

const RADIUS := .4
const HEIGHT := .8
const Indoor = preload("res://house/indoor_nav.gd")
var indoor := Indoor.new()
# Distant population records do not need a native collision world.
var walker: TerrainSpace:
	get:
		if walker==null: walker = TerrainSpace.new()
		return walker
var route := PackedVector3Array()
var index := 0
var planned := Vector3.INF
var cooldown := 0
var keep_steps := false

func feet() -> Vector3:
	return Vector3(position.x,elevation,position.y)

func setup(parts: Array) -> bool:
	# TerrainSpace owns one walker. Mirror the same static house for the animal.
	var heights := PackedFloat64Array()
	heights.resize(17*17)
	heights.fill(-.18)
	for x in [-1,0]:
		for z in [-1,0]:
			if not walker.add_tile(Vector2i(x,z),heights): return false
	for i in parts.size():
		var box: AABB = parts[i]
		var area := Rect2(box.position.x,box.position.z,box.size.x,box.size.z)
		if not walker.add_wall(i+1,area,snappedf(box.position.y,.001),snappedf(box.end.y,.001)):
			return false
	indoor.build(parts,RADIUS,HEIGHT,.035)
	return spawn_walker()

func spawn_walker() -> bool:
	return spawn_at(feet())

func spawn_at(point: Vector3) -> bool:
	# Keep 5 mm clearance from grid-aligned risers when leaving a tread.
	return walker.spawn(point,{"radius":RADIUS-.005,"height":HEIGHT,"step_height":Indoor.STEP})

func sees(point: Vector3) -> bool:
	var eye := feet()+Vector3.UP*.67
	var hit := walker.cast_static_3d(eye,point-eye,.01)
	return not hit.is_empty() and not hit.id

func reached(radius: float, _clear: Callable) -> bool:
	return absf(elevation-goal_y) < .35 and position.distance_to(goal) <= radius and sees(Vector3(goal.x,goal_y+.67,goal.y))

func plan(target: Vector3) -> void:
	planned = target
	cooldown = 15
	index = 0
	route = local_route(feet(),target)

func local_route(origin: Vector3,target: Vector3) -> PackedVector3Array:
	var graph := indoor.graph
	var start := graph.get_closest_point(origin)
	var end := graph.get_closest_point(target)
	if start < 0 or end < 0: return []
	if graph.get_point_position(start).distance_to(origin) > .55: return []
	if absf(graph.get_point_position(end).y-target.y) > .5: return []
	return indoor.corners(start,end,keep_steps)

func move_step(speed: float, _clear: Callable) -> void:
	if speed == 0. or (mode == Mode.CHASE and reached(.85,_clear)):
		advance(Vector2.ZERO)
		return
	var target := Vector3(goal.x,goal_y,goal.y)
	cooldown -= 1
	if target.distance_to(planned) > .45 or (index >= route.size() and cooldown <= 0):
		plan(target)
	var velocity := Vector2.ZERO
	while index < route.size():
		var p := route[index]
		var delta := Vector2(p.x,p.z)-position
		if delta.length() < .005 or can_skip_corner(delta):
			index += 1
			continue
		velocity = (delta*60.).limit_length(speed)
		break
	advance(velocity)

func can_skip_corner(_delta: Vector2) -> bool:
	return false

func advance(velocity: Vector2) -> void:
	if not walker.tick(velocity):
		push_error("Creature walker tick failed")
		return
	var actual: Vector3 = walker.state().feet
	position = Vector2(actual.x,actual.z)
	elevation = actual.y
