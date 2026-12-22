extends "res://house/district_creature.gd"

const Stream = preload("res://chunk_physics.gd")
const DISTRICT_BEACON := 1000000
var stream: Stream
var planner := preload("res://house/creature_planner.gd").new()
var resident := {}
var dirty := true
var last_cell := Vector2i(-1,-1)
var loads := 0
var evictions := 0
var creature_id := 0
const MAX_HP := 40
const SPACING := RADIUS*2.
var hp := MAX_HP
var hit_until := 0
var strike_at := 0
var ready_at := 0
var lunging := false
var motion_origin: Vector2
var motion_height := 0.
var residual := Vector2.ZERO
var neighbors := PackedVector3Array()
const Trip = preload("res://house/creature_trip.gd")
var trip := Trip.new()
var clock := {}
var projected_tick := -1
var sim_tick := 0:
	get: return sim_tick if clock.is_empty() else clock.tick
var reschedule := false
const SAVE_FIELDS := ["position","elevation","mode","goal","goal_y","focus","source","remaining",
	"reason","route","index","planned","cooldown","sim_tick","offline","reschedule"]

func refresh_trip() -> void:
	if not offline or projected_tick==sim_tick: return
	projected_tick = sim_tick
	if not trip.points.is_empty():
		var p := trip.sample(sim_tick)
		position = Vector2(p.x,p.z)
		elevation = p.y
	if trip.expires>=0: remaining = maxi(0,trip.expires-sim_tick)

func invalidate(cells: Array,_revision: int) -> void:
	refresh_trip()
	for cell in cells: drop(cell)
	route.clear()
	index = 0
	planned = Vector3.INF
	last_cell = Vector2i(-1,-1)
	if offline:
		trip.cancel()
		reschedule = true

func drop(cell: Vector2i) -> void:
	if resident.erase(cell):
		walker.release_cell(cell,true)
		evictions += 1
		dirty = true

func load_area(area: Rect2) -> bool:
	var offset := Vector2.ONE*stream.side/2
	var lo := Vector2i(((area.position+offset)/stream.size_m).floor())
	var hi := Vector2i(((area.end+offset)/stream.size_m).floor())
	for x in range(lo.x,hi.x+1):
		for z in range(lo.y,hi.y+1):
			var cell := Vector2i(x,z)
			if resident.has(cell) or not stream.bounds(cell).has_area(): continue
			var data := planner.geometry(stream,cell)
			if data.is_empty(): return false
			if not walker.publish_cell(cell,data.shapes): return false
			resident[cell] = data.buildings
			dirty = true
			loads += 1
	return true

# Route points and sensory memory are in world coordinates. Releasing the
# solids behind a walker never removes its physical state or its target.
func prepare_step() -> bool:
	var cell := stream.cell_at(feet())
	if cell.x < 0: return false
	if cell != last_cell:
		for old: Vector2i in resident.keys():
			if (old-cell).length_squared()>2: drop(old)
		last_cell = cell
	return load_area(Rect2(position,Vector2.ZERO).grow(8.))

func rebuild_graph() -> void:
	# Main-thread searches add and remove their two endpoints synchronously.
	# Share the fixed corner graph only for exactly the same collision cells.
	var key := resident.keys()
	key.sort()
	if planner.graphs.has(key):
		var cached: Array = planner.graphs[key]
		homes = cached[0]
		bounds = cached[1]
		streets = cached[2]
		dirty = false
		return
	homes = []
	bounds = []
	streets = AStar3D.new()
	var lots := {}
	for group in resident.values():
		for lot in group: lots[lot.id] = lot
	for lot in lots.values():
		if lot.has("house"):
			homes.append(lot.house)
			bounds.append(lot.footprint)
		add_corners(lot.footprint)
	if planner.graphs.size()>=64: planner.graphs.erase(planner.graphs.keys()[0])
	planner.graphs[key] = [homes,bounds,streets]
	dirty = false

func plan(target: Vector3) -> void:
	if not offline:
		var shared := planner.shared_path(creature_id,feet(),target)
		if not shared.is_empty():
			planned = target
			cooldown = 30
			index = 0
			route = shared
			return
		if not planner.acquire(creature_id,feet(),target): return
	if not load_area(Rect2(position,Vector2(target.x,target.z)-position).abs().grow(18.)):
		route.clear()
		return
	if elevation==0. and target.y==0. and clear_street(feet(),target):
		planned = target
		cooldown = 30
		index = 0
		route = PackedVector3Array([target])
		return
	if dirty: rebuild_graph()
	super(target)

func simulate(state: Dictionary, sounds: Array, now: int, others: Dictionary, selected: bool, world: TerrainSpace = null) -> bool:
	sim_tick = now
	var player: Vector3 = state.feet
	if not selected:
		strike_at = 0
		if not offline: sleep_at_distance()
		# An unrelated sound must not dirty a trip crossing a cell on this tick.
		var audible := []
		for sound in sounds:
			var dy: float = elevation-sound.height
			if position.distance_squared_to(sound.point)+dy*dy < sound.radius*sound.radius:
				audible.append(sound)
		dispatch(audible)
	else:
		if offline:
			# This tick belongs to the physical walker, not both movement models.
			if not trip.points.is_empty():
				var prior := trip.sample(now-1)
				position = Vector2(prior.x,prior.z)
				elevation = prior.y
			if not wake(): return false
		if not prepare_step(): return false
		neighbors.clear()
		var here := position
		for id in others:
			if id==creature_id: continue
			var point: Vector3 = others[id]
			if here.distance_squared_to(Vector2(point.x,point.z))<25.:
				neighbors.append(point)
		if (not free_segment(position,position,elevation) or occupied(position,state,world)) and not find_room(state,world):
			sleep_at_distance()
			return true
		motion_origin = position
		motion_height = elevation
		var visible := feet().distance_to(player) <= (4. if state.height < 1.4 else 7.) and sees(player+Vector3.UP*state.height*.6)
		# Only the joint solver can stop a lunge at contact or transfer its motion.
		lunging = world != null and visible and strike_at > 0 and strike_at-now <= 5
		tick(Vector2(player.x,player.z),visible,sounds,Callable(),player.y)
	return true

# Earlier walkers have already reserved their new positions this tick.
# Later walkers still occupy their old positions. Test the entire sweep.
func free_segment(start: Vector2, end: Vector2, y: float) -> bool:
	for p in neighbors:
		if absf(p.y-y)>=HEIGHT: continue
		var q := Vector2(p.x,p.z)
		var closest := start if start==end else Geometry2D.get_closest_point_to_segment(q,start,end)
		if closest.distance_squared_to(q)<SPACING*SPACING: return false
	return true

# L0 arrivals may share an abstract destination. Reserve a reachable spot
# on the same floor before restoring physical movement.
func occupied(p: Vector2, state: Dictionary, world: TerrainSpace) -> bool:
	if not world: return false
	var player: Vector3 = state.feet
	if elevation < player.y+state.height-.001 and elevation+HEIGHT > player.y+.001 and p.distance_to(Vector2(player.x,player.z)) < .720:
		return true
	return world.robot_at(Vector3(p.x,elevation,p.y),RADIUS)

func find_room(state: Dictionary, world: TerrainSpace) -> bool:
	for ring in range(1,6):
		for i in ring*12:
			var d := Vector2.from_angle(TAU*i/(ring*12.))*(SPACING+.02)*ring
			var p := position+d
			if not free_segment(p,p,elevation) or occupied(p,state,world): continue
			if not walker.cast(position,d,RADIUS,0,elevation+.001,elevation+HEIGHT).is_empty(): continue
			if not spawn_at(Vector3(p.x,elevation,p.y)): continue
			position = p
			residual = Vector2.ZERO
			planned = Vector3.INF
			return true
	return false

func steer(velocity: Vector2) -> Vector2:
	if neighbors.is_empty() or velocity.is_zero_approx(): return velocity
	var ahead := velocity.normalized()*.36
	if free_segment(position,position+ahead,elevation): return velocity
	var step := velocity/60.
	var queued := velocity if free_segment(position,position+step,elevation) else Vector2.ZERO
	var indoors := building(feet())>=0
	if indoors and not queued.is_zero_approx(): return queued
	# Prefer passing on the right. In narrow passages slow down and queue.
	for angle in [.5,-.5,1.,-1.,1.52,-1.52]:
		if indoors and absf(angle)>1.: break
		var probe := ahead.rotated(angle)
		if indoors: probe = probe.limit_length(.14)
		if not free_segment(position,position+probe,elevation): continue
		if not walker.cast(position,probe,RADIUS,0,elevation+Indoor.STEP,elevation+HEIGHT).is_empty(): continue
		return velocity.rotated(angle)
	return queued

func can_skip_corner(delta: Vector2) -> bool:
	if index+1>=route.size() or delta.length()>.45 or neighbors.is_empty(): return false
	var p := route[index+1]
	var next := Vector2(p.x,p.z)-position
	if absf(p.y-elevation)>Indoor.STEP:
		if delta.length()>.15: return false
		next = next.limit_length(.25)
	return walker.cast(position,next,RADIUS,0,elevation+Indoor.STEP,elevation+HEIGHT).is_empty()

func advance(velocity: Vector2) -> void:
	var before := feet()
	if strike_at>0:
		velocity = (goal-position).normalized()*3.5 if lunging else Vector2.ZERO
	elif mode==Mode.CHASE and not velocity.is_zero_approx() and absf(goal_y-elevation)<.05:
		# Resume direct pursuit after a sidestep instead of returning to a
		# waypoint occupied by the preceding animal.
		if walker.cast(position,goal-position,RADIUS,0,elevation+.001,elevation+HEIGHT).is_empty():
			velocity = (goal-position).normalized()*velocity.length()
	super(steer(velocity))
	# Terrain slides and changes in support height can alter the actual sweep.
	if not free_segment(Vector2(before.x,before.z),position,elevation) and spawn_at(before):
		position = Vector2(before.x,before.z)
		elevation = before.y

func snapshot() -> Dictionary:
	var record := {"id":creature_id,"revision":stream.edits.version,"random":rng.state,"trip":trip.snapshot()}
	record.hp = hp
	record.strike_at = strike_at
	record.ready_at = ready_at
	for field in SAVE_FIELDS: record[field] = get(field)
	return record

func restore_record(data: Dictionary) -> Error:
	if not data.get("hp",MAX_HP) is int or data.get("hp",MAX_HP)<1 or data.get("hp",MAX_HP)>MAX_HP: return ERR_FILE_CORRUPT
	if not data.get("strike_at",0) is int or not data.get("ready_at",0) is int: return ERR_FILE_CORRUPT
	hp = data.get("hp",MAX_HP)
	strike_at = data.get("strike_at",0)
	ready_at = data.get("ready_at",0)
	for field in SAVE_FIELDS:
		if typeof(data.get(field)) != typeof(get(field)): return ERR_FILE_CORRUPT
	var saved := Trip.new()
	if not data.get("trip") is Dictionary or not saved.restore(data.trip): return ERR_FILE_CORRUPT
	if not data.get("random") is int or not data.get("revision") is int: return ERR_FILE_CORRUPT
	if not data.mode in Mode.values() or data.sim_tick < 0 or data.index < 0 or data.index > data.route.size(): return ERR_FILE_CORRUPT
	var p := Vector3(data.position.x,data.elevation,data.position.y)
	if not p.is_finite() or stream.cell_at(p).x < 0 or not data.goal.is_finite() or not is_finite(data.goal_y): return ERR_FILE_CORRUPT
	if not data.focus.is_finite(): return ERR_FILE_CORRUPT
	for point in data.route:
		if not point.is_finite(): return ERR_FILE_CORRUPT
	if not saved.times.is_empty():
		if not data.offline or saved.times[0]>data.sim_tick or saved.due<data.sim_tick: return ERR_FILE_CORRUPT
		if saved.sample(data.sim_tick).distance_to(p)>.01: return ERR_FILE_CORRUPT
	if not data.offline:
		if not load_area(Rect2(data.position,Vector2.ZERO).grow(8.)) or not spawn_at(p): return ERR_INVALID_DATA
	for field in SAVE_FIELDS: set(field,data[field])
	rng.state = data.random
	trip = saved
	last_cell = Vector2i(-1,-1)
	if offline: unload()
	if data.revision != stream.edits.version: invalidate([],stream.edits.version)
	return OK

func unload() -> void:
	for cell in resident.keys(): drop(cell)
	homes = []
	bounds = []
	streets = AStar3D.new()
	dirty = true

func wake() -> bool:
	if not prepare_step() or not spawn_walker(): return false
	offline = false
	trip.cancel()
	trip.heard = []
	trip.expires = -1
	route.clear()
	index = 0
	planned = Vector3.INF
	return true

func sleep_at_distance() -> void:
	residual = Vector2.ZERO
	offline = true
	reschedule = true
	trip.expires = sim_tick+remaining if mode != Mode.WANDER else -1
	route.clear()
	index = 0
	unload()

func schedule_travel() -> void:
	var target := Vector3(goal.x,goal_y,goal.y)
	var shared := planner.shared_path(creature_id,feet(),target)
	if not shared.is_empty():
		planned = target
		if reason=="blocked": reason = "replanned"
		trip.schedule(feet(),shared,sim_tick,3.5 if mode==Mode.CHASE else 2.4)
		if not resident.is_empty(): unload()
		return
	if not planner.acquire(creature_id,feet(),target):
		trip.cancel()
		reschedule = true
		return
	keep_steps = true
	plan(target)
	keep_steps = false
	# A floor template may now have a wall across its door. Verify every
	# segment against the current world before releasing the temporary cells.
	var prev := feet()
	for p in route:
		var origin := Vector2(prev.x,prev.z)
		var delta := Vector2(p.x,p.z)-origin
		var y := maxf(prev.y,p.y)
		if not walker.cast(origin,delta,RADIUS-.005,0,y+.001,y+HEIGHT).is_empty():
			route.clear()
			break
		prev = p
	if route.is_empty():
		trip.cancel()
		reason = "blocked"
	else:
		if reason == "blocked": reason = "replanned"
		trip.schedule(feet(),route,sim_tick,3.5 if mode == Mode.CHASE else 2.4)
	route.clear()
	index = 0
	unload()

func rest(why: String) -> void:
	trip.cancel()
	focus = goal
	change(Mode.SEARCH,why,240)
	trip.expires = sim_tick+remaining

func dispatch(sounds: Array) -> void:
	refresh_trip()
	var expired := trip.expires >= 0 and sim_tick >= trip.expires
	var due := trip.due >= 0 and sim_tick >= trip.due
	if not reschedule and not due and not expired and sounds == trip.heard: return
	var replan := reschedule
	reschedule = false
	trip.heard = sounds
	if due:
		if mode == Mode.CHASE:
			rest("lost")
		else:
			trip.cancel()
			trip.holding = true
	if expired:
		if mode == Mode.SEARCH:
			change(Mode.WANDER,"idle",0)
			trip.expires = -1
		else:
			rest("timeout")
	if mode != Mode.CHASE:
		var old_source := source
		var old_mode := mode
		hear(sounds)
		if mode == Mode.INVESTIGATE:
			var live := false
			for sound in sounds:
				if sound.id == source and Vector2(position.distance_to(sound.point),elevation-sound.height).length() < sound.radius:
					live = true
					break
			if live:
				trip.expires = -1
				if old_mode != mode or source != old_source or planned.distance_to(Vector3(goal.x,goal_y,goal.y)) > .45:
					replan = true
			elif trip.holding:
				rest("arrived")
			elif trip.expires < 0:
				trip.expires = sim_tick+600
	if replan and mode in [Mode.CHASE,Mode.INVESTIGATE]: schedule_travel()
