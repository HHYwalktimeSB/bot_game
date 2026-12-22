extends "res://house/collection_mission.gd"
const Sensor = preload("res://house/depth_sensor.gd")
const SEARCH := 10
const SURVEY := 11
var sensor := Sensor.new()
var scans: Array[Vector3] = []
var target := Vector3.ZERO
var detected := false
var survey_yaw := 0.0
var first_rise := -1
var first_detection := -1
var previous_y := 0.0

func start(world: TerrainSpace, origin: Vector3, noise_seed := 0) -> void:
	if noise_seed!=0:
		if not world.sensor_noise(1,noise_seed):
			phase = FAILED
			return
		sensor.noisy = true
		sensor.rng.seed = noise_seed
		height_tolerance = .025
	space = world
	home = origin
	previous_y = home.y
	phase = SEARCH
	deadline = 900

func observe(row: Dictionary) -> void:
	if detected:
		return
	# The camera frame contains the capture pose, before this movement step.
	var frame := space.resource_frame(1)
	if frame.size()!=183 or frame[2]!=0:
		return
	for i in frame[22]:
		var offset := 23+i*10
		if frame[offset+2]!=1 or frame[offset+3]<60 or previous_y<=home.y+Sensor.STEP:
			continue
		var c := frame.decode_s16(18)*.0001
		var s := frame.decode_s16(20)*.0001
		var f := frame.decode_s16(offset+4)
		var l := frame.decode_s16(offset+6)
		target = home-Vector3(frame.decode_s16(16)+s*f+c*l,0,frame.decode_s16(14)+c*f-s*l)*.001
		target.y = previous_y+frame.decode_s16(offset+8)*.001-.25
		detected = true
		first_detection = row.tick
		print("Camera tick=",row.tick," target=",target)
		break

func integrate(pos: Vector3, tick: int) -> void:
	scans.append(pos)
	var graph := nav.graph
	for p in sensor.scan(space,pos):
		var key := Vector2i(roundi(p.x/Sensor.CELL),roundi(p.z/Sensor.CELL))
		if sensor.noisy:
			# Fuse observations in grid coordinates, preserving separate floors.
			p.x = key.x*Sensor.CELL
			p.z = key.y*Sensor.CELL
			p.y = snappedf(p.y,.02)
		var nearby: Array = nav.columns.get_or_add(key,[])
		var known := false
		for id in nearby:
			if absf(graph.get_point_position(id).y-p.y)<.035:
				known = true
		if known:
			continue
		var id := graph.get_point_count()
		graph.add_point(id,p)
		nearby.append(id)
		for dir in [Vector2i.RIGHT,Vector2i.DOWN,Vector2i.LEFT,Vector2i.UP]:
			for other in nav.columns.get(key+dir,[]):
				if absf(graph.get_point_position(other).y-p.y)<=Sensor.STEP:
					graph.connect_points(id,other)
	if graph.get_point_count()==0:
		phase = FAILED
		return
	var queue := [graph.get_closest_point(pos)]
	var seen := {queue[0]:true}
	var best := -INF
	var next := Vector3.ZERO
	var grabbing := false
	# Score only the connected component that the robot can reach.
	for id in queue:
		var p := graph.get_point_position(id)
		for other in graph.get_point_connections(id):
			if not seen.has(other):
				queue.append(other)
				seen[other] = true
		if p.y>home.y+.05 and first_rise<0:
			first_rise = tick
			print("Observed reachable rise tick=",tick," at ",p)
		if detected and absf(p.y-target.y)<.045:
			for i in Nav.DIRS.size():
				if (p+Nav.DIRS[i]*1.25).distance_to(target)<.18:
					var score := -pos.distance_to(p)
					if not grabbing or score>best:
						grabbing = true
						face = i
						best = score
						next = p
		if grabbing:
			continue
		# Prefer rising terrain and viewpoints with unexplored neighbours.
		var novelty := INF
		for old in scans:
			novelty = minf(novelty,p.distance_to(old))
		if novelty<.78:
			continue
		var score := p.y*6+minf(novelty,2.3)-pos.distance_to(p)*.36
		var cell := Vector2i(roundi(p.x/Sensor.CELL),roundi(p.z/Sensor.CELL))
		for side in [Vector2i.RIGHT,Vector2i.LEFT,Vector2i.UP,Vector2i.DOWN]:
			var unknown := true
			for neighbor in nav.columns.get(cell+side*2,[]):
				if absf(graph.get_point_position(neighbor).y-p.y)<.5:
					unknown = false
			if unknown:
				score += .35
		if detected:
			score -= p.distance_to(target)*2
		if score>best:
			best = score
			next = p
	if best==-INF:
		phase = FAILED
		return
	path = nav.route(pos,next)
	cursor = 0
	deadline = tick+900
	phase = OUTBOUND if grabbing else SEARCH
	print("Scan ",scans.size()," pos=",pos," cells=",graph.get_point_count()," next=",next," grab=",grabbing)
	if path.is_empty():
		phase = FAILED

func update(row: Dictionary) -> void:
	if sensor.noisy:
		row = row.duplicate()
		row.merge(space.localization(1),true)
	var pos := Vector3(row.x,row.y,row.z)
	if phase==FAILED or phase==DONE:
		return
	if row.tick>deadline or not row.error.is_empty():
		phase = FAILED
		return
	observe(row)
	previous_y = row.y
	if phase==SURVEY:
		if not detected and absf(row.yaw-survey_yaw)<TAU:
			space.radio(1,-999,0)
			return
		phase = SEARCH
		integrate(pos,row.tick)
		return
	if phase==SEARCH:
		if path.is_empty():
			integrate(pos,row.tick)
			return
		if cursor==path.size():
			if not detected and pos.y>home.y+Sensor.STEP:
				phase = SURVEY
				survey_yaw = row.yaw
			else:
				integrate(pos,row.tick)
			return
		if follow(pos,row.tick):
			space.radio(1,roundi((home.z-pos.z)*100),roundi((home.x-pos.x)*100))
		return
	if phase==GRAB and row.held:
		item = row.held
	super.update(row)
