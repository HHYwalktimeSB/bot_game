extends RefCounted
const Nav = preload("res://house/indoor_nav.gd")
enum { OUTBOUND, GRAB, RETURN, DELIVER, DONE, FAILED }
var nav := Nav.new()
var phase := FAILED
var path := PackedVector3Array()
var cursor := 0
var home: Vector3
var item: int
var face: int
var deadline: int
var height_tolerance := .001
var space: TerrainSpace

func begin(world: TerrainSpace, parts: Array, start: Vector3, target: Vector3, resource: int) -> bool:
	space = world
	home = start
	item = resource
	var solids := parts.duplicate()
	for shape in space.yard_shapes():
		if shape.visible:
			var rect: Rect2 = shape.rect
			solids.append(AABB(Vector3(rect.position.x,shape.bottom,rect.position.y),
				Vector3(rect.size.x,shape.height,rect.size.y)))
	nav.build(solids)
	var choice := nav.pickup(home,target,space,item)
	if choice.is_empty():
		return false
	face = choice.face
	path = choice.path
	cursor = 0
	phase = OUTBOUND
	deadline = 900
	return true

func update(row: Dictionary) -> void:
	var pos := Vector3(row.x,row.y,row.z)
	if row.tick>deadline or not row.error.is_empty() or (row.held and row.held!=item):
		phase = FAILED
		return
	if phase==GRAB and row.held!=0 and row.held==item:
		path = nav.route(pos,home)
		if path.is_empty():
			phase = FAILED
			return
		cursor = 0
		phase = RETURN
		deadline = row.tick+900
	if phase==OUTBOUND or phase==RETURN:
		if not follow(pos,row.tick):
			return
		phase = GRAB if phase==OUTBOUND else DELIVER
	if phase==GRAB:
		space.radio(1,1000,face)
	elif phase==DELIVER:
		space.radio(1,-1000,0)
		if row.finished and row.delivered==1:
			phase = DONE

func follow(pos: Vector3, tick: int) -> bool:
	while cursor<path.size():
		var diff := pos-path[cursor]
		# The footprint may still rest on the previous tread at an edge.
		var tolerance := Nav.STEP if cursor+1<path.size() else height_tolerance
		if Vector2(diff.x,diff.z).length()>=.031 or absf(diff.y)>tolerance:
			break
		cursor += 1
		deadline = tick+900
	if cursor<path.size():
		var d := home-path[cursor]
		space.radio(1,roundi(d.z*100),roundi(d.x*100))
		return false
	return true
