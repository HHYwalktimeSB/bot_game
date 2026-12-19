extends SceneTree
const Stream = preload("res://chunk_physics.gd")
const Geometry = preload("res://city_geometry.gd")
var slot := "res://build/edits-%d" % Time.get_ticks_usec()

func _initialize() -> void:
	var stream := Stream.new()
	var ok := stream.configure_world(42,slot) and check_edits(stream) and native_deletion(stream) and machines(stream)
	stream.free()
	print("Geometry edits ",ok)
	quit(0 if ok else 1)

func check_edits(stream: Stream) -> bool:
	var geo := Geometry.new(stream)
	var id := Vector3i(524288,42,1)
	var plan := {"kind":"物流仓库","footprint":Rect2(30, -1, 5, 2),"size":Vector3(5,4,2)}
	var left := Vector2(31,0)
	var right := Vector2(33,0)
	if geo.cast(left,Vector2.ZERO).has("id"):
		return false
	if not stream.stage_geometry(id,plan,0) or geo.cast(left,Vector2.ZERO).has("id"):
		return false
	if stream.commit_geometry() != OK or geo.cast(left,Vector2.ZERO).get("lot") != id:
		return false
	if stream.stage_geometry(id,{},0) or not stream.stage_geometry(id,{},1):
		return false
	var file := stream.edits._file
	stream.edits._file = slot + "/missing/path/broken"
	if stream.commit_geometry()==OK or stream.edits.pending.is_empty() or geo.revision!=1:
		return false
	stream.edits._file = file
	if stream.commit_geometry()!=OK or geo.cast(right,Vector2.ZERO).has("id"):
		return false
	var next := Stream.new()
	var success := next.configure_world(42,slot)
	if success:
		var other := Geometry.new(next)
		success = other.revision==2 and not other.cast(right,Vector2.ZERO).has("id")
	next.free()
	return success and stream.active.is_empty()

func native_deletion(stream: Stream) -> bool:
	var geo := Geometry.new(stream)
	var center: Vector2 = stream.city_layout.districts[stream.city_layout.starter].center
	var base := stream.cell_at(Vector3(center.x,0,center.y))
	for x in range(-2,3):
		for z in range(-2,3):
			var key := base+Vector2i(x,z)
			for b in stream.generate_cell(key).buildings:
				if b.footprint == b.part:
					continue
				if not geo.ensure_cell(key) or not stream.stage_geometry(b.id,{},2):
					return false
				if stream.commit_geometry()!=OK:
					return false
				var other := Stream.new()
				var ok := other.configure_world(42,slot)
				if ok:
					var reload := Geometry.new(other)
					ok = reload.revision==3
					for cell in other.edits.cells(b.footprint):
						var p: Vector2 = other.bounds(cell).intersection(b.footprint).get_center()
						var result := reload.cast(p,Vector2.ZERO)
						ok = ok and result.ready and not result.has("id")
				other.free()
				return ok
	return false

func machines(stream: Stream) -> bool:
	var geo := Geometry.new(stream)
	if geo.request_cell(Vector2i.ZERO)!="Pending" or geo.request_cell(Vector2i.ZERO)!="Pending":
		return false
	geo.supply(1)
	if geo.request_cell(Vector2i.ZERO)!="Ready" or geo.request_cell(Vector2i.LEFT)!="OutOfBounds":
		return false
	var wasm := FileAccess.get_file_as_bytes("res://bin/drive.wasm")
	if not geo.world.add_program(1,wasm,Vector2.ZERO,false).is_empty():
		return false
	# Warm identical coverage before committing a new wall.
	if not geo.step_programs():
		return false
	geo.world.radio(1,1000,1000)
	var plan := {"kind":"物流仓库","footprint":Rect2(-2,-2,4,0.1),"size":Vector3(4,4,0.1)}
	if not stream.stage_geometry(Vector3i(524288,5,6),plan,3):
		return false
	var file := stream.edits._file
	stream.edits._file = slot + "/missing/path/broken"
	var before := geo.world.snapshots()
	var failed := not geo.step_programs() and geo.status=="Failed"
	stream.edits._file = file
	if not failed or geo.world.snapshots()!=before or geo.revision!=3 or stream.edits.pending.is_empty():
		return false
	for i in 119:
		if not geo.step_programs():
			return false
	var row: Dictionary = geo.world.snapshots()[0]
	if row.tick!=120 or not is_equal_approx(row.z,-1.1):
		return false
	if not geo.world.add_program(2,wasm,Vector2(-3999,0),false).is_empty():
		return false
	return not geo.step_programs() and geo.status=="OutOfBounds" and geo.world.snapshots()[0].tick==120
