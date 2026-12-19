extends SceneTree
const Stream = preload("res://chunk_physics.gd")
const Geometry = preload("res://city_geometry.gd")
const A := Vector3i(524288,18,1)
const B := Vector3i(524288,18,2)
var failures := 0

func check(ok: bool, label: String) -> void:
	if not ok:
		failures+=1
		push_error(label)

func plan(x: float, height := 3.0) -> Dictionary:
	return {"kind":"物流仓库","footprint":Rect2(x,-1,4,2),"size":Vector3(4,height,2)}

func collider(tile: StaticBody3D, id: Vector3i) -> Node:
	for child in tile.get_children():
		if child.has_meta("building_id") and child.get_meta("building_id")==id:
			return child
	return null

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var slot := "user://incremental_%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]
	var s := Stream.new()
	root.add_child(s)
	if not s.configure_world(42,slot):
		quit(1)
		return
	s.set_physics_process(false)
	var g := Geometry.new(s)
	var w := g.world
	var left := s.cell_at(Vector3.ZERO)
	var right := left+Vector2i.RIGHT
	var aid := s.edits.stable_id(A)
	var bid := s.edits.stable_id(B)
	var wasm := FileAccess.get_file_as_bytes("res://bin/drive.wasm")
	check(w.spawn(Vector3.ZERO) and w.add_program(1,wasm,Vector2(64,0),false).is_empty(),"spawn")
	g.budget_bytes=0
	check(g.warm_spawn(1)=="Deferred" and g.loaded.is_empty(),"warmup byte limit")
	g.budget_bytes=8*1024*1024
	check(g.warm_spawn(1)=="Pending" and g.loaded.size()==1,"batch size")
	check(g.warm_spawn(1)=="Ready" and w.state().tick==0 and w.snapshots()[0].tick==0,"no clock advancement")
	check(w.touch(left) and w.touch(right),"warm coverage")
	var tile := StaticBody3D.new()
	s.add_child(tile)
	s.floors[left]=tile
	s.active[left]={"data":s.generate_cell(left)}
	s.city_layout.attach_colliders(tile,s.active[left].data)
	var before := w.cache_stats()
	check(s.stage_geometry(A,plan(30),0) and s.stage_geometry(B,plan(10),0),"stage shared")
	check(s.commit_geometry()==OK and g.revision==1,"commit shared")
	check(g.references.get(aid)==2 and g.references.get(bid)==1,"reference counts")
	check(w.cast(Vector2(33,0),Vector2.ZERO,0,0,0,1).get("id")==aid,"immediate cross-seam visibility")
	var keep := collider(tile,B)
	check(keep!=null and collider(tile,A)!=null,"floor colliders")
	await physics_frame
	await physics_frame
	var ray := PhysicsRayQueryParameters3D.create(Vector3(31,8,0),Vector3(31,-1,0))
	check(tile.get_world_3d().direct_space_state.intersect_ray(ray).get("collider")==tile,"Godot seam shape")
	check(s.stage_geometry(A,plan(40,6),1),"stage move")
	var path := s.edits._file
	s.edits._file=slot+"/missing/sub/file"
	check(s.commit_geometry()!=OK and g.revision==1 and s.edits.pending.has(A),"retry retained")
	check(w.cast(Vector2(31,0),Vector2.ZERO,0,0,0,1).get("id")==aid and g.references.get(aid)==2,"failed edit isolation")
	s.edits._file=path
	check(s.commit_geometry()==OK and g.references.get(aid)==1,"move and resize")
	check(not w.cast(Vector2(31,0),Vector2.ZERO,0,0,0,1).has("id") and w.cast(Vector2(41,0),Vector2.ZERO,0,0,4,5).get("id")==aid,"old removed new visible")
	check(collider(tile,A)==null and collider(tile,B)==keep and s.floors[left]==tile,"reuse unrelated shape")
	await physics_frame
	await physics_frame
	check(tile.get_world_3d().direct_space_state.intersect_ray(ray).is_empty(),"Godot old shape released")
	check(s.active[left].data.buildings==s.generate_cell(left).buildings,"incremental vs generated")
	check(s.stage_geometry(A,{},2) and s.stage_geometry(B,{},2) and s.commit_geometry()==OK,"batch removal")
	check(not g.references.has(aid) and not g.references.has(bid) and collider(tile,B)==null,"removed")
	check(w.cache_stats().bytes==before.bytes and w.cache_stats().loads==before.loads and w.cache_stats().evictions==before.evictions,"no republication")
	var next := Stream.new()
	check(next.configure_world(42,slot) and next.edits.version==3 and next.edits.changes[A].is_empty(),"durable deletion")
	next.free()
	s.free()
	print("incremental geometry failures ",failures)
	quit(int(failures>0))
