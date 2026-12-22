extends SceneTree
const District = preload("res://house/district.gd")
const Mission = preload("res://house/explore_mission.gd")

var noise_seed := 0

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
	mission.start(space,home,noise_seed)
	if mission.nav.graph.get_point_count()!=0 or mission.detected:
		return false
	var picked := false
	var up := 0
	var down := 0
	var previous := home.y
	var peak := 0.0
	var row: Dictionary
	for i in 45000:
		row = space.snapshots()[0]
		var delta: float = row.y-previous
		if delta>0 and mission.first_rise<0:
			return false
		if absf(delta)>.001:
			if absf(absf(delta)-.16)>.001:
				return false
			if delta>0:
				up += 1
			else:
				down += 1
		previous = row.y
		if noise_seed:
			var estimate := space.localization(1)
			peak = maxf(peak,Vector2(estimate.x-row.x,estimate.z-row.z).length())
		mission.update(row)
		if row.held==21 and not picked:
			if absf(row.y-target.y)>.001 or mission.target.distance_to(target)>(.10 if noise_seed else .01):
				return false
			picked = true
			print("Picked at ",i," return ",mission.path.size())
		if mission.phase==Mission.FAILED:
			break
		if mission.phase==Mission.DONE:
			var finish := Vector3(row.x,row.y,row.z).distance_to(home)
			print("Delivered seed=%d tick=%d peak_mm=%.1f target_mm=%.1f home_mm=%.1f" % [noise_seed,i,peak*1000,mission.target.distance_to(target)*1000,finish*1000])
			if noise_seed and peak<.002:
				return false
			var visible := {}
			for shape in space.yard_shapes():
				visible[shape.id] = shape.visible
			if not visible.get(20,false) or visible.get(21,true) or up!=20 or down!=20:
				return false
			return mission.first_rise>=0 and mission.first_detection>mission.first_rise and picked and row.held==0 and row.delivered==1 and Vector3(row.x,row.y,row.z).distance_to(home)<.1
		space.step_programs()
	push_error("cursor=%s state=%s"%[mission.cursor,row])
	return false

func check_occlusion(district) -> bool:
	district.space = TerrainSpace.new()
	district.publication.clear()
	district.transforms[0] = Transform3D.IDENTITY
	if not district.publish(1):
		return false
	var space: TerrainSpace = district.space
	var start := Vector3(1,0,-2.5)
	for closed in [false,true]:
		if closed and not space.add_wall(99,Rect2(.1,-3.05,1.65,.1),0,3):
			return false
		var mission := Mission.new()
		mission.start(space,start)
		mission.integrate(start,0)
		if mission.nav.graph.get_point_count()==0 or (mission.first_rise>=0)==closed:
			return false
	print("Stair entrance visibility control passed")
	return true

func _initialize():
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		noise_seed = int(args[0])
		if noise_seed<=0 or noise_seed>4294967295:
			quit(1)
			return
	var district := District.new()
	var ok := district.prepare(1) and check_occlusion(district) and run(district,Vector3(3,0,-1.5),Vector3(6.5,3.2,-6))
	if ok:
		ok = run(district,Vector3(3,0,-1.5),Vector3(6.5,3.2,-2))
	district.cam.free()
	district.label.free()
	district.free()
	quit(0 if ok else 1)
