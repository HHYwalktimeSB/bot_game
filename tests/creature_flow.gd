extends SceneTree

const Planner = preload("res://house/creature_planner.gd")
const Animal = preload("res://house/stream_creature.gd")

# Minimal streamed tile using the real TerrainSpace collision cache.
class Street:
	var side := 512
	var size_m := 512
	var edits := {"version":0}
	var housing = self
	var wall := true
	func bounds(cell: Vector2i) -> Rect2:
		return Rect2(-256,-256,512,512) if cell==Vector2i.ZERO else Rect2()
	func cell_at(_p: Vector3) -> Vector2i:
		return Vector2i.ZERO
	func generate_cell(_cell: Vector2i) -> Dictionary:
		return {"buildings":[],"state":true}
	func shapes(_data: Dictionary) -> Array:
		if not wall: return []
		return [{"stable_id":7,"footprint":Rect2(-1,-7,2,14),"size":Vector3(2,3,14)}]

func _initialize():
	var street := Street.new()
	var ok := verify(street)
	street.housing = null
	print("M5 shared flow ",ok)
	quit(0 if ok else 1)

func verify(street: Street) -> bool:
	var planner := Planner.new()
	var player := Vector3(10,0,0)
	for i in 100:
		planner.update(street,player,Vector3.INF,32)
		if planner.local_field.finished: break
	if not planner.local_field.finished or planner.builds!=1: return false
	var field = planner.local_field
	for i in 24:
		var a := Animal.new(Vector2(-10,i*.5-6),i+1)
		a.planner = planner
		a.creature_id = i+1
		a.change(Animal.Mode.CHASE,"seen",120)
		a.plan(player)
		if a.route.size()<2 or a.route[-1]!=player: return false
		var p := a.position
		for step in a.route:
			var end := Vector2(step.x,step.z)
			if not field.clear(p,end): return false
			p = end
	if planner.shared.size()!=24 or planner.flow_total!=24: return false
	var moved := player+Vector3(1,0,0)
	planner.update(street,moved,Vector3.INF,32)
	if planner.local_field!=field: return false
	var from := Vector3(-10,0,0)
	var route := planner.shared_path(25,from,moved)
	if route.is_empty() or route[-1]!=moved: return false
	if not planner.shared_path(26,from,moved+Vector3.UP*3.2).is_empty(): return false
	street.wall = false
	street.edits.version += 1
	planner.update(street,moved,Vector3.INF,32)
	if planner.local_field==field or planner.shared_path(27,from,moved).size()!=1: return false
	planner.update(street,player+Vector3(6,0,0),Vector3.INF,32)
	if planner.builds!=3: return false
	for i in 16:
		planner.step_us = 20000
		planner.update(street,player,Vector3.INF,32)
	if planner.quota!=4: return false
	planner.step_us = 5000
	planner.update(street,player,Vector3.INF,32)
	if planner.quota<=4: return false
	var emitter := Vector2(-50,0)
	planner.update(street,player,Vector3.INF,32,[{"point":emitter,"height":0.}])
	for i in 30:
		if planner.field.finished: break
		planner.update(street,player,Vector3.INF,32)
	var waiting := {}
	for i in range(1,21):
		planner.pending[i] = true
		waiting[i] = true
	var ids := []
	planner.add_requests(ids,{},{},waiting)
	if ids.size()<2: return false
	for id in ids:
		if planner.shared_path(id,Vector3(-40,0,0),Vector3(-50,0,0)).size()!=1: return false
	return true
