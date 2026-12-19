extends SceneTree
const Stream = preload("res://chunk_physics.gd")
const Geometry = preload("res://city_geometry.gd")

class TestStream extends Stream:
	var broken := Vector2i(-1,-1)
	var failures := 0
	func generate_cell(cell: Vector2i) -> Dictionary:
		if cell==broken:
			failures+=1
		return {"state":null if cell==broken else {}, "buildings":[]}

var failures := 0

func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	var stream := TestStream.new()
	stream.side = 320
	stream.size_m = 64
	var geo := Geometry.new(stream)
	var w := geo.world
	var bytes := FileAccess.get_file_as_bytes("res://bin/drive.wasm")
	for x in [-147.0,-19.01,-19.0,19.0,146.99,147.0]:
		var p := Vector2(x,0)
		var plan := w.prepare_cells(PackedVector2Array([p]),320,64,false,Vector2.ZERO)
		var reference := Geometry.new(stream)
		var ok := reference.ensure_area(Rect2(p,Vector2.ZERO).grow(13))
		check(plan.status==reference.status and (not ok or plan.cells==reference.loaded),"edge %s"%x)
	check(w.program_positions().is_empty(),"empty fleet")
	check(w.add_program(2,bytes,Vector2(64,0),false).is_empty(),"second")
	check(w.add_program(1,bytes,Vector2(-64,0),false).is_empty(),"first")
	check(w.program_positions()==PackedVector2Array([Vector2(-64,0),Vector2(64,0)]),"ID order")
	var keep := Vector2i(2,2)
	check(geo.ensure_cell(keep),"resident")
	w.protect([keep])
	var before := w.snapshots()
	stream.broken = Vector2i(3,2)
	check(not geo.step_programs() and geo.status=="Failed","second robot failed")
	check(geo.loaded==[keep] and w.snapshots()==before,"fleet rollback")
	check(w.spawn(Vector3(0,0,64)),"player")
	stream.broken = Vector2i(2,3)
	check(not geo.advance_world({}) and geo.status=="Failed","player failed")
	check(geo.loaded==[keep] and w.state().tick==0 and w.snapshots()==before,"player rollback")
	stream.broken = Vector2i(-1,-1)
	var tile := PackedFloat64Array()
	tile.resize(289)
	check(w.add_tile(Vector2i(2,2),tile),"terrain")
	check(not geo.advance_world({}) and geo.status=="Rejected","missing player terrain")
	check(geo.loaded==[keep] and w.state().tick==0 and w.snapshots()==before,"controller rollback")
	check(geo.step_programs() and geo.loaded.size()==3,"retry")
	w.trim(0,0,0)
	check(geo.loaded==[keep] and geo.step_programs() and geo.loaded.size()==3,"reload after trim")
	geo.high_water=1
	geo.low_water=0
	check(geo.ensure_cell(Vector2i.ZERO),"remote")
	geo.trim()
	check(geo.loaded.size()==3 and not geo.loaded.has(Vector2i.ZERO),"working set before remote")
	geo.budget_bytes=0
	geo.trim()
	check(geo.loaded==[keep],"byte budget wins over fleet retention")

	var moving := Geometry.new(stream)
	check(moving.world.add_program(1,bytes,Vector2(0,-18.9),false).is_empty(),"moving")
	moving.world.radio(1,1000,1000)
	var ahead := Vector2i(2,1)
	var predicted := false
	stream.broken=ahead
	stream.failures=0
	for i in 900:
		if not moving.step_programs():
			check(false,"movement step")
			break
		if i==0:
			check(moving.loaded==[keep],"initial coverage")
		if stream.broken==ahead and stream.failures:
			check(moving.status=="Ready" and not moving.loaded.has(ahead),"failed prediction is optional")
			stream.broken=Vector2i(-1,-1)
		var p := moving.world.program_positions()[0]
		if not predicted and p.y > -19 and moving.loaded.has(ahead):
			predicted=true
			stream.geometry_changed.emit([ahead],1)
			check(not moving.loaded.has(ahead),"invalidate prefetched block")
		if p.y < -32:
			break
	var pos := moving.world.program_positions()[0]
	check(stream.failures==1 and predicted,"retry prefetch before coverage crosses")
	var row: Dictionary = moving.world.snapshots()[0]
	check(pos==Vector2(row.x,row.z) and pos.y < -32 and Vector2i(2,1) in moving.loaded,"cross seam")
	stream.free()
	print("fleet geometry failures ",failures)
	quit(int(failures>0))
