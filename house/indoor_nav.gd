extends RefCounted

# Local house coordinates. Each column may have several distinct supports.
const CELL := .125
const RADIUS := .32
const STEP := .18
const HEIGHT := 1.0
const DIRS := [Vector3.FORWARD,Vector3.LEFT,Vector3.BACK,Vector3.RIGHT]
class Grid extends AStar3D:
	func _estimate_cost(a: int,b: int) -> float:
		var d := (get_point_position(a)-get_point_position(b)).abs()
		return d.x+d.z

var graph := Grid.new()
var columns := {}

func build(parts: Array, radius := RADIUS, height := HEIGHT, padding := .065) -> void:
	graph.clear()
	columns.clear()
	var bands := {}
	for box: AABB in parts:
		var lo := Vector2(box.position.x,box.position.z)
		var hi := Vector2(box.end.x,box.end.z)
		var margin := radius+padding
		for x in range(ceili((lo.x-margin)/CELL),floori((hi.x+margin)/CELL)+1):
			for z in range(ceili((lo.y-margin)/CELL),floori((hi.y+margin)/CELL)+1):
				var key := Vector2i(x,z)
				var p := Vector2(key)*CELL
				var dist := p.distance_to(p.clamp(lo,hi))
				if dist<margin:
					bands.get_or_add(key,[]).append(Vector3(box.position.y,box.end.y,dist))
	for key: Vector2i in bands:
		var heights := {}
		for band: Vector3 in bands[key]:
			if band.z>=radius or band.y>3.201 or band.y<-.001:
				continue
			var y := snappedf(band.y,.001)
			if heights.has(y):
				continue
			heights[y] = true
			var clear := true
			for other: Vector3 in bands[key]:
				if other.x<y+height-.001 and other.y>y+.001 and (other.z<radius or other.y>y+STEP):
					clear = false
					break
			if clear:
				var id := graph.get_point_count()
				graph.add_point(id,Vector3(key.x*CELL,y,key.y*CELL))
				columns.get_or_add(key,[]).append(id)
	for key: Vector2i in columns:
		for dir in [Vector2i.RIGHT,Vector2i.DOWN]:
			for a in columns[key]:
				for b in columns.get(key+dir,[]):
					if absf(graph.get_point_position(a).y-graph.get_point_position(b).y)<=STEP:
						graph.connect_points(a,b)

func route(start: Vector3, goal: Vector3) -> PackedVector3Array:
	if graph.get_point_count()==0:
		return []
	var a := graph.get_closest_point(start)
	var b := graph.get_closest_point(goal)
	if graph.get_point_position(a).distance_to(start)>.1 or graph.get_point_position(b).distance_to(goal)>.1:
		return []
	return corners(a,b)

func corners(a: int, b: int, keep_steps := false) -> PackedVector3Array:
	var path := graph.get_point_path(a,b)
	var result := PackedVector3Array()
	for i in path.size():
		if i>0 and i+1<path.size():
			var d := path[i+1]-path[i]*2+path[i-1]
			if absf(d.x)+absf(d.z)<.001 and (not keep_steps or (path[i].y==path[i-1].y and path[i].y==path[i+1].y)):
				continue
		result.append(path[i])
	return result

func pickup(start: Vector3, target: Vector3, space: TerrainSpace, item: int) -> Dictionary:
	var best := INF
	var choice := {}
	for i in DIRS.size():
		var goal: Vector3 = target-DIRS[i]*1.25
		var hit := space.cast(Vector2(goal.x,goal.z),Vector2(target.x-goal.x,target.z-goal.z),0,1,goal.y+.25,goal.y+.48)
		if hit.get("id")!=item:
			continue
		var path := route(start,goal)
		if path.is_empty():
			continue
		var cost := 0.0
		for j in range(1,path.size()):
			cost += path[j].distance_to(path[j-1])
		if cost<best:
			best = cost
			choice = {"path":path,"face":i}
	return choice
