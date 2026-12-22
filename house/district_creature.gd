extends "res://house/stair_creature.gd"

# All lots share one local floor graph. Outside, connect visible corners of
# expanded footprints so long trips do not need a fine grid across the city.
const PORTAL := Vector3(3,0,1)
var homes := []
var bounds: Array[Rect2] = []
var streets := AStar3D.new()

func setup_district(district) -> bool:
	homes = district.transforms
	for cell in district.publication:
		if not walker.publish_cell(cell,district.publication[cell]): return false
	build_interior(district.parts)
	for lot in district.plans:
		bounds.append(lot.footprint)
		add_corners(lot.footprint)
	return spawn_walker()

func build_interior(parts: Array) -> void:
	var solids := parts.duplicate()
	# Extend the floor graph over the level paving outside the front door.
	solids.append(AABB(Vector3(2,-.2,0),Vector3(2,.2,1.5)))
	indoor.build(solids,RADIUS,HEIGHT,.035)

func add_corners(rect: Rect2) -> void:
	var outer := rect.grow(RADIUS+.12)
	for x in [outer.position.x,outer.end.x]:
		for z in [outer.position.y,outer.end.y]:
			add_street_point(Vector3(x,0,z),36.)

func building(point: Vector3) -> int:
	var p := Vector2(point.x,point.z)
	for i in bounds.size():
		if bounds[i].has_point(p): return i
	return -1

func clear_street(a: Vector3,b: Vector3) -> bool:
	var delta := b-a
	return walker.cast(Vector2(a.x,a.z),Vector2(delta.x,delta.z),RADIUS,0,.02,HEIGHT).is_empty()

func add_street_point(p: Vector3, reach: float) -> int:
	var id := streets.get_point_count()
	streets.add_point(id,p)
	for other in id:
		var q := streets.get_point_position(other)
		if p.distance_squared_to(q) <= reach*reach and clear_street(p,q):
			streets.connect_points(id,other)
	return id

func outside(a: Vector3,b: Vector3) -> PackedVector3Array:
	if clear_street(a,b): return [b]
	var start := add_street_point(a,INF)
	var end := add_street_point(b,INF)
	var path := streets.get_point_path(start,end)
	streets.remove_point(end)
	streets.remove_point(start)
	return path

func inside(lot: int,a: Vector3,b: Vector3) -> PackedVector3Array:
	var xf: Transform3D = homes[lot]
	var inv := xf.affine_inverse()
	var path := local_route(inv*a,inv*b)
	for i in path.size(): path[i] = xf*path[i]
	return path

func plan(target: Vector3) -> void:
	planned = target
	cooldown = 30
	index = 0
	route.clear()
	var a := feet()
	var b := target
	var from := building(a)
	var to := building(b)
	# A moving target can trigger a replan several times during a doorway
	# crossing. Continue from the paving instead of backtracking to the portal.
	if from < 0 and to >= 0:
		var local: Vector3 = homes[to].affine_inverse()*a
		if local.z <= PORTAL.z+.05 and local.z >= 0 and absf(local.x-PORTAL.x)<.1:
			from = to
	if from >= 0 and from == to:
		route = inside(from,a,b)
		return
	var result := PackedVector3Array()
	if from >= 0:
		var exit_point: Vector3 = homes[from]*PORTAL
		result = inside(from,a,exit_point)
		if result.is_empty(): return
		a = exit_point
	if to >= 0: b = homes[to]*PORTAL
	var street := outside(a,b)
	if street.is_empty(): return
	result.append_array(street)
	if to >= 0:
		var last := inside(to,b,target)
		if last.is_empty(): return
		result.append_array(last)
	route = result
