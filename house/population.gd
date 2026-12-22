extends RefCounted

const Animal = preload("res://house/stream_creature.gd")
const DISTRICT_BEACON = Animal.DISTRICT_BEACON
const Index = preload("res://house/creature_index.gd")
const Spawns = preload("res://house/creature_spawns.gd")
# Untouched spawns have no route, combat state or consumed random numbers.
# The world seed and stable ID reconstruct their initial RNG on first use.
class Spawn:
	var creature_id: int
	var position: Vector2
	var offline := true

	func _init(id: int,p: Vector2):
		creature_id = id
		position = p

	func feet() -> Vector3:
		return Vector3(position.x,0,position.y)

const MAX_ID := 2147483647
const MAX_ACTIVE := 256
const STARTER_GROUP := 4
var active_limit := 32
const WINDUP := 18
const BITE_RECOVERY := 72
const PLAYER_HP := 100
var player_hp := PLAYER_HP
var hurt_until := 0
var swing_ready := 0
var swing_requested := false
var stream: Animal.Stream
var indoor: Animal.Indoor
var initial_count := 0
var live := {}
var deaths := {}
var spatial := Index.new()
var saves := preload("res://house/creature_save.gd").new()
var planner := preload("res://house/creature_planner.gd").new()
var clock := {"tick":0}
var sim_tick := 0:
	set(value):
		sim_tick = value
		clock.tick = value

var beacon := false
var pulse := false
var destination := Vector3.INF
# Untouched distant listeners need only a beacon position and memory deadline
# until their first route slot. Replace entries; the autosave shares values.
var waiting := {}
var sampled_destination := Vector3.INF
var notice := ""
var notice_until := 0

func rebuild_index(queue := {}) -> void:
	spatial = Index.new()
	planner.pending = queue
	for a in live.values():
		if a is Spawn:
			spatial.index_spawn(a.creature_id,stream.cell_at(a.feet()))
		else:
			a.clock = clock
			spatial.track(a)

func create_animal(id: int, p: Vector2) -> Animal:
	var a := Animal.new(p,stream._seed+id-1)
	a.creature_id = id
	a.stream = stream
	a.planner = planner
	if indoor == null:
		a.build_interior(stream.housing.parts)
		indoor = a.indoor
	else:
		a.indoor = indoor
	return a

func materialize(id: int) -> Animal:
	var entry = live[id]
	if entry is Animal: return entry
	var a := create_animal(id,entry.position)
	a.offline = true
	a.clock = clock
	live[id] = a
	return a

func start(geo, home: Vector2, count: int, budget := 32) -> bool:
	if budget<1 or budget>MAX_ACTIVE: return false
	active_limit = budget
	stream = geo.stream
	if FileAccess.file_exists(stream.wildlife_file()):
		var error := restore()
		if error != OK:
			push_error("Cannot restore %s: %s" % [stream.wildlife_file(),error_string(error)])
			return false
	else:
		if count < 1 or count > MAX_ID: return false
		# Allocate once per new world. No generation is performed on cell entry.
		var spawns := Spawns.new(stream)
		var starters := mini(count,STARTER_GROUP)
		for i in 64:
			var p := home+Vector2.from_angle(i*2.399963)*(9.+float(i%7))
			var hit: Dictionary = geo.cast(p,Vector2.ZERO,.4,0,.05,.8)
			if not hit.ready or hit.has("id") or not spawns.reserve(p): continue
			var id := live.size()+1
			var a := create_animal(id,p)
			a.offline = id>active_limit
			if not a.offline and (not a.prepare_step() or not a.spawn_walker()): continue
			live[id] = a
			if live.size()==starters: break
		if live.size()!=starters: return false
		for id in range(starters+1,count+1):
			var p := spawns.next(home)
			if not p.is_finite(): return false
			live[id] = Spawn.new(id,p)
		initial_count = count
		rebuild_index()
		if checkpoint()!=OK: return false
	stream.geometry_changed.connect(invalidate)
	stream.tree_exiting.connect(autosave)
	return true

func invalidate(cells: Array, revision: int) -> void:
	for a in spatial.active.values(): a.invalidate(cells,revision)
	# A route can cross an edited cell far from its current location.
	for id in spatial.navigating.keys():
		var a: Animal = live[id]
		a.invalidate(cells,revision)
		spatial.track(a)
		saves.capture(a)

func census() -> Dictionary:
	var active := spatial.active.size()
	var travelling := spatial.moving.size()
	var idle := live.size()-active-travelling
	return {"initial":initial_count,"active":active,"idle":idle,"travelling":travelling,"dead":deaths.size()}

func nearest(point: Vector3, radius := INF, local_only := false) -> int:
	var closest := 0
	for id in (spatial.active if local_only else live):
		var d: float = live[id].feet().distance_to(point)
		if d <= radius:
			radius = d
			closest = id
	return closest

# Only the main thread touches live actors. The journal worker receives
# detached value records, and no death is published until its barrier succeeds.
const CONFIRM_LIMIT := 128
var pending_hits := {}
var lethal_hits := []
var writing_hits := []
var journal_thread := Thread.new()

func request_kill(id: int,cause: String) -> Error:
	if not live.has(id): return ERR_DOES_NOT_EXIST
	if pending_hits.has(id): return OK
	if pending_hits.is_empty():
		var tree := Engine.get_main_loop() as SceneTree
		tree.process_frame.connect(pump_hits)
	var point: Vector3 = live[id].feet()
	lethal_hits.append({"id":id,"tick":sim_tick,"feet":point,"cell":stream.cell_at(point),"cause":cause,"batch":true})
	pending_hits[id] = true
	spatial.next_refresh = 0
	return OK

func kill(id: int, cause: String) -> Error:
	if pending_hits.has(id): return ERR_ALREADY_IN_USE
	return request_kill(id,cause)

func kill_many(ids: Array, cause: String) -> Error:
	var unique := {}
	for id in ids:
		if not id is int or unique.has(id): return ERR_INVALID_PARAMETER
		if not live.has(id): return ERR_DOES_NOT_EXIST
		if pending_hits.has(id): return ERR_ALREADY_IN_USE
		unique[id] = true
	for id in ids: request_kill(id,cause)
	return OK

func stop_hits() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree.process_frame.is_connected(pump_hits): tree.process_frame.disconnect(pump_hits)

func reject_hits(error: Error) -> Error:
	for id in pending_hits:
		var a = live[id]
		if a is Animal and a.offline:
			a.reschedule = true
			spatial.track(a)
	pending_hits.clear()
	spatial.next_refresh = 0
	writing_hits = []
	lethal_hits = []
	stop_hits()
	notice = "Death log failed: "+error_string(error)
	notice_until = sim_tick+180
	return error

func commit_hits() -> Error:
	if lethal_hits.is_empty() or not writing_hits.is_empty(): return OK
	if saves.compactor.is_alive(): return OK
	saves.finish_merge()
	writing_hits = lethal_hits
	lethal_hits = []
	var job := saves.commit_deaths.bind(stream.wildlife_file(),writing_hits)
	var error := journal_thread.start(job)
	if error!=OK: return reject_hits(error)
	return OK

func pump_hits(wait := false) -> Error:
	if journal_thread.is_started():
		if not wait and journal_thread.is_alive(): return OK
		var error: Error = journal_thread.wait_to_finish()
		if error!=OK: return reject_hits(error)
	var count := writing_hits.size() if wait else mini(CONFIRM_LIMIT,writing_hits.size())
	for i in count:
		var death: Dictionary = writing_hits.pop_back()
		saves.enqueue_death(stream.wildlife_file(),death)
		remove_dead(death.id,death)
		if death.cause in ["player_melee","test"]:
			notice = "Killed #%d" % death.id
			notice_until = sim_tick+24
	if pending_hits.is_empty(): stop_hits()
	elif not wait and writing_hits.is_empty(): saves.maintain(stream.wildlife_file(),sim_tick)
	return commit_hits()

# Only explicit save/load and scene exit may wait for a running WAL job.
func flush_hits() -> Error:
	saves.finish_merge()
	while not pending_hits.is_empty():
		var error := pump_hits(true)
		if error!=OK: return error
	return OK

func remove_dead(id: int,death: Dictionary) -> void:
	var a = live[id]
	pending_hits.erase(id)
	deaths[id] = death
	planner.pending.erase(id)
	waiting.erase(id)
	spatial.erase(id)
	live.erase(id)
	saves.dirty.erase(id)
	if a is Animal:
		a.trip.cancel()
		a.unload()

func choose_house() -> void:
	if live.is_empty(): return
	var origin: Vector3 = live.values()[0].feet()
	# Query lot metadata only. Do not publish a district just to select a room.
	var choices: Array[Vector3] = []
	for lot in stream.city_layout.generator.buildings(Rect2(Vector2(origin.x,origin.z),Vector2.ZERO).grow(100.)):
		if not stream.housing.eligible(lot,stream.edits): continue
		var room := stream.housing.District.house_transform(lot)*Vector3(6,3.2,-6)
		if room.distance_to(origin) <= 100.: choices.append(room)
	choices.sort_custom(func(a,b): return a.distance_squared_to(origin) < b.distance_squared_to(origin))
	if not choices.is_empty():
		destination = choices[(choices.find(destination)+1)%choices.size()]
		beacon = false

func melee_clear(world: TerrainSpace, player: Vector3, a: Animal, reach: float) -> bool:
	if a.offline or absf(a.elevation-player.y)>.5 or player.distance_to(a.feet())>reach: return false
	var start := a.feet()+Vector3.UP*.58
	var finish := player+Vector3.UP*.72
	var hit := world.cast_static_3d(start,finish-start,.06)
	if hit.is_empty() or hit.id or not a.sees(finish): return false
	# A rear attacker cannot strike through the front row.
	for other in spatial.active.values():
		if other==a or other.offline: continue
		var closest := Geometry3D.get_closest_point_to_segment(other.feet()+Vector3.UP*.4,start,finish)
		if closest.y<other.elevation or closest.y>other.elevation+Animal.HEIGHT: continue
		if Vector2(closest.x,closest.z).distance_to(other.position)<Animal.RADIUS: return false
	return true

func swing(world: TerrainSpace, player: Vector3) -> void:
	if sim_tick<swing_ready or player_hp<=0: return
	swing_ready = sim_tick+24
	var target: Animal
	var best := 1.7
	for a in spatial.active.values():
		if not pending_hits.has(a.creature_id) and melee_clear(world,player,a,best):
			target = a
			best = player.distance_to(a.feet())
	notice_until = sim_tick+24
	notice = "Miss"
	if not target: return
	if target.hp<=20:
		var error := request_kill(target.creature_id,"player_melee")
		notice = "Confirming #%d" % target.creature_id if error==OK else error_string(error)
	else:
		target.hp -= 20
		target.hit_until = sim_tick+8
		notice = "Hit #%d  -20" % target.creature_id

func combat(world: TerrainSpace, player: Vector3) -> void:
	if swing_requested:
		swing_requested = false
		swing(world,player)
	var error := commit_hits()
	if error!=OK:
		notice = error_string(error)
		notice_until = sim_tick+180
	for a in spatial.active.values():
		if pending_hits.has(a.creature_id) or player_hp<=0 or a.offline or a.mode!=Animal.Mode.CHASE:
			a.strike_at = 0
			continue
		if a.strike_at>0:
			if sim_tick<a.strike_at: continue
			a.strike_at = 0
			a.ready_at = sim_tick+BITE_RECOVERY
			if sim_tick>=hurt_until and melee_clear(world,player,a,1.3):
				player_hp = maxi(0,player_hp-8)
				hurt_until = sim_tick+45
		elif sim_tick>=a.ready_at and melee_clear(world,player,a,1.2):
			a.strike_at = sim_tick+WINDUP

func simulate(world: TerrainSpace) -> bool:
	if not prepare_motion(world,null): return false
	return finish_motion(world,[])

# Bin the same reservations as the small-group scan. A walker sees both
# previous and already resolved peer positions within its five-metre probe.
static func bin_key(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x/5.),floori(p.z/5.))

static func add_peer(bins: Dictionary,id: int,p: Vector3) -> void:
	var key := bin_key(p)
	if not bins.has(key): bins[key] = {}
	bins[key][id] = p

static func near_peers(bins: Dictionary,p: Vector3) -> Dictionary:
	var key := bin_key(p)
	var peers := {}
	for x in range(key.x-1,key.x+2):
		for y in range(key.y-1,key.y+2):
			var cell := Vector2i(x,y)
			if bins.has(cell): peers.merge(bins[cell])
	return peers

func prepare_motion(world: TerrainSpace, rows: Variant) -> bool:
	sim_tick += 1
	var state := world.state()
	var player: Vector3 = state.feet
	var sounds := []
	if pulse:
		sounds.append({"id":0,"point":Vector2(player.x,player.z),"height":player.y,"radius":24.})
		pulse = false
	var robots := world.snapshots() if beacon or rows!=null else []
	if beacon:
		for bot in robots:
			if bot.id == mini(2,robots.size()):
				sounds.append({"id":bot.id,"point":Vector2(bot.x,bot.z),"height":bot.y,"radius":18.})
				break
	if destination.is_finite():
		sounds.append({"id":DISTRICT_BEACON,"point":Vector2(destination.x,destination.z),"height":destination.y,"radius":150.})
	# All listeners hear the same immutable samples on the same tick.
	# Cache peer coordinates once, then replace each reservation as it moves.
	if destination!=sampled_destination:
		for id in waiting:
			var memory: Array = waiting[id]
			if memory[1]<0: waiting[id] = [memory[0],sim_tick+600]
		sampled_destination = destination
	planner.update(stream,player,destination,spatial.active.size(),sounds)
	planner.begin(spatial.active)
	var actors := {}
	var ids := spatial.select_ids(stream,player,robots if rows!=null else [],sounds,sim_tick,planner.reserved,live,active_limit,pending_hits)
	# Keep the first large sound fan-out separate from graph construction.
	# A reserved request always runs, even under continuous sound.
	if ids.size()-spatial.active.size()>32 and planner.reserved==0 and not sounds.is_empty():
		planner.used = true
	var defer_beacon := destination.is_finite() and ids.size()-spatial.active.size()>32
	planner.add_requests(ids,spatial.active,waiting,spatial.navigating)
	var use_grid := spatial.selected.size()>48
	var bins := {}
	for id in spatial.active:
		if spatial.selected.has(id):
			actors[id] = live[id].feet()
			if use_grid: add_peer(bins,id,actors[id])
	for id in ids:
		if planner.extra.has(id) and (planner.shared.size()>=planner.quota or (planner.shared.size()>=4 and Time.get_ticks_usec()>=planner.deadline)): break
		if pending_hits.has(id):
			# Keep a stationary physical body while awaiting confirmation.
			if rows!=null and spatial.active.has(id):
				var body: Animal = live[id]
				body.motion_height = body.elevation
				rows.append({"id":id,"origin":body.position,"residual":Vector2.ZERO,"feet":body.feet(),"mass":50.,"capacity":0.})
			continue
		if defer_beacon and not planner.extra.has(id) and live[id] is Spawn and not spatial.selected.has(id) and id!=planner.reserved:
			# A second emitter must not force every distant listener to wake.
			# Resolve competing audible sounds through the normal hearing code.
			var competing := false
			if sounds.size()>1:
				var p: Vector3 = live[id].feet()
				for sound in sounds:
					if sound.id==DISTRICT_BEACON: continue
					if p.distance_squared_to(Vector3(sound.point.x,sound.height,sound.point.y))<sound.radius*sound.radius:
						competing = true
						break
			if not competing:
				waiting[id] = [destination,-1]
				planner.pending[id] = true
				continue
		var a := materialize(id)
		if waiting.has(id):
			var memory: Array = waiting[id]
			waiting.erase(id)
			var point: Vector3 = memory[0]
			var expiry: int = memory[1]
			if expiry<0 or expiry>sim_tick:
				a.change(Animal.Mode.INVESTIGATE,"heard",600 if expiry<0 else expiry-sim_tick,DISTRICT_BEACON)
				a.goal = Vector2(point.x,point.z)
				a.goal_y = point.y
				a.trip.expires = expiry
				a.reschedule = true
			saves.capture(a)
		var sleeping := a.offline
		var serial := a.trip.serial
		var expires := a.trip.expires
		var heard := a.trip.heard
		var retry := a.reschedule
		var selected := spatial.selected.has(id)
		var peers := actors
		if use_grid and selected:
			if actors.has(id): bins[bin_key(actors[id])].erase(id)
			var center := a.trip.sample(sim_tick-1) if sleeping and not a.trip.points.is_empty() else a.feet()
			peers = near_peers(bins,center)
		if not a.simulate(state,sounds,sim_tick,peers,selected,world if rows != null else null): return false
		if a.offline: actors.erase(id)
		else:
			actors[id] = a.feet()
			if use_grid: add_peer(bins,id,actors[id])
		if sleeping or a.offline: spatial.track(a)
		# A plain cell crossing is already encoded by the absolute-time trip.
		if a.offline and (not sleeping or serial!=a.trip.serial or expires!=a.trip.expires or heard!=a.trip.heard or retry!=a.reschedule):
			saves.capture(a)
		if rows != null and not a.offline:
			rows.append({"id":a.creature_id,"origin":a.motion_origin,"residual":a.residual,"feet":actors[id],"mass":50.,"capacity":90.})
	return true

func finish_motion(world: TerrainSpace, rows: Array) -> bool:
	for row in rows:
		var a: Animal = live[row.id]
		a.residual = row.residual
		if a.position == row.resolved: continue
		a.position = row.resolved
		if not a.spawn_at(a.feet()):
			# Contact shortened a step off a tread. The old support can still
			# be under the resolved footprint, above the proposed fall height.
			if a.motion_height<=a.elevation: return false
			a.elevation = a.motion_height
			if not a.spawn_at(a.feet()): return false
	if writing_hits.is_empty() and (sim_tick%60==0 or saves.compactor.is_started()):
		saves.maintain(stream.wildlife_file(),sim_tick)
	combat(world,world.state().feet)
	if sim_tick%300==0 or (saves.deferred and not saves.writer.is_alive()):
		for a in spatial.active.values(): saves.capture(a)
		saves.submit(stream.wildlife_file(),{"sim_tick":sim_tick,"destination":destination,
			"pulse":pulse,"beacon":beacon,"queue":planner.pending.keys(),"waiting":waiting.duplicate(),"prefer_local":planner.prefer_local,"sampled":sampled_destination})
	planner.step_us = Time.get_ticks_usec()-planner.step_start
	return true

func checkpoint(manual := false) -> Error:
	var result := flush_hits()
	if result!=OK: return result
	if live.size()+deaths.size()!=initial_count: return ERR_INVALID_DATA
	if manual:
		var drained := saves.flush_deaths()
		if drained!=OK: return drained
	var actors := []
	var ids := PackedInt32Array()
	var points := PackedVector2Array()
	for id in live:
		var a = live[id]
		if a is Spawn:
			ids.append(id)
			points.append(a.position)
		else:
			actors.append(a.snapshot())
	var record := {"format":3,"total":initial_count,"sim_tick":sim_tick,"live":actors,"dead":deaths.values(),
		"spawn_ids":ids,"spawn_points":points,
		"destination":destination,"pulse":pulse,"beacon":beacon,"queue":planner.pending.keys(),"waiting":waiting,"prefer_local":planner.prefer_local,"sampled":sampled_destination}
	var path := stream.wildlife_file(manual)
	if not manual:
		saves.flush()
		# The full snapshot already includes queued and failed deaths. Only
		# retire those records after the replacement has succeeded.
		saves.finish_deaths()
		record.generation = "%d_%d_%d" % [Time.get_unix_time_from_system(),OS.get_process_id(),Time.get_ticks_usec()]
	var error := saves.atomic_write(path,record,true)
	if error==OK and not manual:
		var old_log := saves.log_path(path,saves.generation)
		saves.reset(record.generation,{},[],sim_tick)
		if FileAccess.file_exists(old_log): DirAccess.remove_absolute(old_log)
		saves.retire_pages(path)
		if FileAccess.file_exists(path+".delta"): DirAccess.remove_absolute(path+".delta")
	return error

func autosave() -> void:
	var error := checkpoint()
	if error != OK: push_error("Wildlife checkpoint: "+error_string(error))

func restore(manual := false) -> Error:
	var confirmed := flush_hits()
	if confirmed!=OK: return confirmed
	var drained := saves.flush_deaths()
	if drained!=OK: return drained
	saves.flush()
	var path := stream.wildlife_file(manual)
	var file := FileAccess.open(path,FileAccess.READ)
	if not file: return FileAccess.get_open_error()
	var data = file.get_var(false)
	file.close()
	if not data is Dictionary or data.has("changes"): return ERR_FILE_CORRUPT
	if not manual:
		var merged := saves.read_delta(path,data)
		if merged!=OK: return merged
	if not data.get("generation","") is String or not data.get("queue",[]) is Array: return ERR_FILE_CORRUPT
	if data.get("format")==1:
		# Existing single-creature slots retain their original population.
		data = {"format":2,"total":1,"sim_tick":data.get("sim_tick"),"live":[data],"dead":[],
			"destination":data.get("destination"),"pulse":data.get("pulse"),"beacon":data.get("beacon")}
	if data.get("format") not in [2,3] or not data.get("total") is int or not data.get("sim_tick") is int: return ERR_FILE_CORRUPT
	if not data.get("live") is Array or not data.get("dead") is Array: return ERR_FILE_CORRUPT
	if not data.get("beacon") is bool or not data.get("pulse") is bool or not data.get("destination") is Vector3: return ERR_FILE_CORRUPT
	if data.destination!=Vector3.INF and not data.destination.is_finite(): return ERR_FILE_CORRUPT
	var ids := PackedInt32Array()
	var points := PackedVector2Array()
	if data.format==3:
		if not data.get("spawn_ids") is PackedInt32Array or not data.get("spawn_points") is PackedVector2Array: return ERR_FILE_CORRUPT
		ids = data.spawn_ids
		points = data.spawn_points
		if ids.size()!=points.size(): return ERR_FILE_CORRUPT
	if data.total<1 or data.total>MAX_ID or data.sim_tick<0 or data.live.size()+data.dead.size()+ids.size()!=data.total: return ERR_FILE_CORRUPT
	if initial_count and initial_count!=data.total: return ERR_INVALID_DATA
	var journal := {}
	var unmerged := []
	if not manual:
		var result := saves.read_deaths(path,data.get("generation",""),data.total,journal)
		if result!=OK: return result
		result = saves.replay(path,data.get("generation",""),data.total,journal)
		if result!=OK: return result
		unmerged = journal.values()
		result = saves.read_segments(path,data.get("generation",""),data.total,journal)
		if result!=OK: return result
	# Validate the entire partition before changing the running population.
	var seen := {}
	var staged := {}
	var dead := deaths.duplicate()
	for row in data.dead+data.live:
		if not row is Dictionary or not row.get("id") is int: return ERR_FILE_CORRUPT
		var id: int = row.id
		if id<1 or id>data.total or seen.has(id): return ERR_FILE_CORRUPT
		seen[id] = true
	for row in data.dead+journal.values():
		if not row.get("feet") is Vector3 or not row.feet.is_finite() or not row.get("cell") is Vector2i: return ERR_FILE_CORRUPT
		if not row.get("tick") is int or row.tick<0 or not row.get("cause") is String or stream.cell_at(row.feet)!=row.cell: return ERR_FILE_CORRUPT
		if not dead.has(row.id): dead[row.id] = row
	var changes: Dictionary = data.get("changes",{})
	var detailed: Array = data.live.duplicate()
	for i in ids.size():
		var id := ids[i]
		var p := points[i]
		if id<1 or id>data.total or seen.has(id) or not p.is_finite() or stream.cell_at(Vector3(p.x,0,p.y)).x<0: return ERR_FILE_CORRUPT
		seen[id] = true
		if dead.has(id): continue
		if changes.has(id): detailed.append(changes[id])
		else: staged[id] = Spawn.new(id,p)
	for id in changes:
		if not seen.has(id): return ERR_FILE_CORRUPT
	for base in detailed:
		if dead.has(base.id): continue
		var row: Dictionary = saves.detached(changes[base.id]) if changes.has(base.id) else base
		if row.get("sim_tick")!=data.sim_tick:
			if not data.has("changes") or not row.get("offline",false) or not row.get("sim_tick") is int or row.sim_tick>data.sim_tick:
				return ERR_FILE_CORRUPT
		# Only compact legacy records that exactly match a fresh actor.
		if data.format==2 and row.id>STARTER_GROUP and row.get("offline")==true and row.get("position") is Vector2:
			var p: Vector2 = row.position
			if not p.is_finite() or stream.cell_at(Vector3(p.x,0,p.y)).x<0 or row.sim_tick<0: return ERR_FILE_CORRUPT
			var original := create_animal(row.id,p)
			original.offline = true
			original.sim_tick = row.sim_tick
			if original.snapshot()==row:
				staged[row.id] = Spawn.new(row.id,p)
				continue
		var a := create_animal(row.id,Vector2.ZERO)
		var error := a.restore_record(row)
		if error != OK: return error
		staged[row.id] = a
	if staged.size()+dead.size()!=data.total: return ERR_FILE_CORRUPT
	# Keep deterministic iteration order across packed and detailed records.
	staged.sort()
	# Budget is a runtime setting, not a property of the save slot.
	var local_count := 0
	for a in staged.values():
		if not a.offline:
			local_count += 1
			if local_count>active_limit: a.sleep_at_distance()
	var pending := {}
	for id in data.get("queue",[]):
		if not id is int or not seen.has(id) or pending.has(id): return ERR_FILE_CORRUPT
		if staged.has(id): pending[id] = true
	var restored_waiting := {}
	if not data.get("waiting",{}) is Dictionary: return ERR_FILE_CORRUPT
	for id in data.get("waiting",{}):
		var memory = data.waiting[id]
		if not id is int or not seen.has(id) or not memory is Array or memory.size()!=2: return ERR_FILE_CORRUPT
		if not memory[0] is Vector3 or not memory[0].is_finite() or not memory[1] is int or memory[1]<-1: return ERR_FILE_CORRUPT
		if dead.has(id): continue
		if not pending.has(id): return ERR_FILE_CORRUPT
		restored_waiting[id] = memory
	if not data.get("prefer_local",false) is bool or not data.get("sampled",data.destination) is Vector3: return ERR_FILE_CORRUPT
	waiting = restored_waiting
	planner.prefer_local = data.get("prefer_local",false)
	sampled_destination = data.get("sampled",data.destination)
	initial_count = data.total
	hurt_until = 0
	swing_ready = 0
	swing_requested = false
	sim_tick = data.sim_tick
	var previous := live
	live = staged
	rebuild_index(pending)
	deaths = dead
	destination = data.destination
	beacon = data.beacon
	pulse = data.pulse
	if manual:
		# A quick load may revert an activated ID to its original spawn.
		for id in live:
			var a = live[id]
			if a is Spawn:
				if previous.get(id) is Spawn: continue
				a = create_animal(id,a.position)
				a.offline = true
				a.sim_tick = sim_tick
			saves.capture(a)
	else:
		saves.reset(data.get("generation",""),data.get("changes",{}),unmerged,sim_tick)
		if saves.generation.is_empty(): return checkpoint()
	return OK

func manual_slot(write: bool) -> void:
	var error := checkpoint(true) if write else restore(true)
	notice = ("Saved" if write else "Restored") if error == OK else error_string(error)
	notice_until = sim_tick+180
