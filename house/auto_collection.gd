extends SceneTree
const District = preload("res://house/district.gd")
const Mission = preload("res://house/collection_mission.gd")

func run(district,home: Vector3,target: Vector3) -> bool:
	district.space = TerrainSpace.new()
	district.publication.clear()
	district.transforms[0] = Transform3D.IDENTITY
	if not district.publish(1):
		return false
	var space: TerrainSpace = district.space
	var code := FileAccess.get_file_as_bytes("res://build/native/house_collect.wasm")
	var rect := Rect2(target.x-.15,target.z-.15,.3,.3)
	if not space.add_resource(21,rect,.5,1,1,target.y) or not space.add_resource(20,rect,.5,2,1,0):
		return false
	if not space.add_program(1,code,Vector2(home.x,home.z),true,home.y,.32,.18).is_empty():
		return false
	var mission := Mission.new()
	if not mission.begin(space,district.parts,home,target,21):
		push_error("No pickup path")
		return false
	print("Outbound ",mission.path.size())
	var picked := false
	var up := 0
	var down := 0
	var previous := home.y
	var row: Dictionary
	for i in 18000:
		row = space.snapshots()[0]
		var delta: float = row.y-previous
		if absf(delta)>.001:
			if absf(absf(delta)-.16)>.001:
				return false
			if delta>0:
				up += 1
			else:
				down += 1
		previous = row.y
		mission.update(row)
		if row.held==21 and not picked:
			if absf(row.y-target.y)>.001:
				return false
			picked = true
			print("Picked at ",i," return ",mission.path.size())
		if mission.phase==Mission.FAILED:
			break
		if mission.phase==Mission.DONE:
			print("Delivered tick=",i," y=",row.y)
			var visible := {}
			for shape in space.yard_shapes():
				visible[shape.id] = shape.visible
			if not visible.get(20,false) or visible.get(21,true) or up!=20 or down!=20:
				return false
			return picked and row.held==0 and row.delivered==1 and Vector3(row.x,row.y,row.z).distance_to(home)<.1
		space.step_programs()
	push_error("cursor=%s state=%s"%[mission.cursor,row])
	return false

func _initialize():
	var district := District.new()
	var ok := district.prepare(1) and run(district,Vector3(3,0,-1.5),Vector3(6.5,3.2,-6))
	if ok:
		var blocked := district.parts.duplicate()
		blocked.append(AABB(Vector3(4.7,3.2,-6.5),Vector3(.2,2.2,1)))
		var nav := Mission.Nav.new()
		nav.build(blocked)
		ok = nav.route(Vector3(3,0,-1.5),Vector3(6.5,3.2,-6)).is_empty()
		print("Sealed bedroom unreachable: ",ok)
	if ok:
		ok = run(district,Vector3(3,0,-2.5),Vector3(6.5,3.2,-2))
	district.cam.free()
	district.label.free()
	district.free()
	quit(0 if ok else 1)
