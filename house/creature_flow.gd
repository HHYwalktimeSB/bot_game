extends RefCounted

# Reverse breadth-first field. A cell points at a reachable cell closer to the
# sink, skipping intermediate hops only after a full-radius swept test.
const STEP := 4.
const DIRS := [Vector2i.RIGHT,Vector2i.DOWN,Vector2i.LEFT,Vector2i.UP,
	Vector2i(1,1),Vector2i(1,-1),Vector2i(-1,1),Vector2i(-1,-1)]
var world := TerrainSpace.new()
var center: Vector2
var radius: float
var revision: int
var tiles := []
var frontier := [Vector2i.ZERO]
var next := {Vector2i.ZERO:Vector2i.ZERO}
var cursor := 0
var failed := false
var finished := false

func _init(stream,target: Vector3,reach: float):
	center = Vector2(target.x,target.z)
	radius = reach
	revision = stream.edits.version
	var offset: Vector2 = Vector2.ONE*stream.side*.5
	var margin := Vector2.ONE*(reach+STEP+1.)
	var lo := Vector2i(((center+offset-margin)/stream.size_m).floor())
	var hi := Vector2i(((center+offset+margin)/stream.size_m).floor())
	for x in range(lo.x,hi.x+1):
		for y in range(lo.y,hi.y+1):
			var cell := Vector2i(x,y)
			if stream.bounds(cell).has_area(): tiles.append(cell)

func clear(a: Vector2,b: Vector2) -> bool:
	return world.cast(a,b-a,.4,0,.001,.8).is_empty()

func point(cell: Vector2i) -> Vector2:
	return center+Vector2(cell)*STEP

func expand(stream,planner,deadline: int) -> void:
	if failed or finished: return
	while not tiles.is_empty():
		var cell: Vector2i = tiles.pop_back()
		var data: Dictionary = planner.geometry(stream,cell)
		if data.is_empty() or not world.publish_cell(cell,data.shapes):
			failed = true
			return
		if Time.get_ticks_usec()>=deadline: return
	while cursor<frontier.size():
		var cell: Vector2i = frontier[cursor]
		cursor += 1
		var p := point(cell)
		var parent: Vector2i = next[cell]
		for d in DIRS:
			var neighbor: Vector2i = cell+d
			if next.has(neighbor) or neighbor.length_squared()*STEP*STEP>radius*radius: continue
			var q := point(neighbor)
			if stream.cell_at(Vector3(q.x,0,q.y)).x<0 or not clear(q,p): continue
			next[neighbor] = parent if parent!=cell and clear(q,point(parent)) else cell
			frontier.append(neighbor)
		if Time.get_ticks_usec()>=deadline: return
	finished = true

func route(a: Vector3,b: Vector3) -> PackedVector3Array:
	if failed or not tiles.is_empty() or a.y!=0. or b.y!=0.: return []
	var start := Vector2(a.x,a.z)
	var end := Vector2(b.x,b.z)
	if start.distance_squared_to(center)>radius*radius or end.distance_squared_to(center)>4.: return []
	if clear(start,end): return [b]
	if end!=center and not clear(center,end): return []
	var nearest := Vector2i(((start-center)/STEP).round())
	for i in range(-1,DIRS.size()):
		var cell: Vector2i = nearest if i<0 else nearest+DIRS[i]
		if not next.has(cell) or not clear(start,point(cell)): continue
		# Connect directly to the furthest visible downstream waypoint.
		while cell!=Vector2i.ZERO and clear(start,point(next[cell])): cell = next[cell]
		var path := PackedVector3Array()
		while cell!=Vector2i.ZERO:
			var p := point(cell)
			path.append(Vector3(p.x,0,p.y))
			cell = next[cell]
		if center!=end: path.append(Vector3(center.x,0,center.y))
		path.append(b)
		return path
	return []
