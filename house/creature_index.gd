extends RefCounted

const Animal = preload("res://house/stream_creature.gd")
var active := {}
var selected := {}
var next_refresh := 0
var last_limit := 0
var last_player := Vector3.INF
var last_robots := PackedVector3Array()
const LOCAL_RADIUS := 96.
const WAKE_PER_STEP := 2
var cells := {}
var locations := {}
var moving := {}
var listeners := {}
var navigating := {}
var timers := {}
var deadlines := {}
var last_sounds := []
var visited := 0

func erase(id: int) -> void:
	active.erase(id)
	moving.erase(id)
	listeners.erase(id)
	navigating.erase(id)
	if locations.has(id):
		var cell: Vector2i = locations[id]
		locations.erase(id)
		cells[cell].erase(id)
		if cells[cell].is_empty(): cells.erase(cell)
	if deadlines.has(id):
		var when: int = deadlines[id]
		deadlines.erase(id)
		timers[when].erase(id)
		if timers[when].is_empty(): timers.erase(when)

# Between successive route points the horizontal path is a straight line.
# Search integer ticks using the same rounding as the position query.
func crossing(a: Animal, cell: Vector2i) -> int:
	var trip := a.trip
	var lo := a.sim_tick
	for i in range(trip.times.bsearch(lo,true),trip.times.size()):
		var hi := trip.times[i]
		if hi<=lo: continue
		if a.stream.cell_at(trip.points[i])==cell:
			lo = hi
			continue
		while hi-lo>1:
			var mid := (lo+hi)>>1
			if a.stream.cell_at(trip.sample(mid))==cell: lo = mid
			else: hi = mid
		return hi
	return trip.due

func index_spawn(id: int, cell: Vector2i) -> void:
	locations[id] = cell
	if not cells.has(cell): cells[cell] = {}
	cells[cell][id] = true

func track(a: Animal) -> void:
	var id := a.creature_id
	if not a.offline and active.has(id): return
	erase(id)
	if not a.offline:
		active[id] = a
		return
	var cell := a.stream.cell_at(a.feet())
	index_spawn(id,cell)
	if a.mode in [Animal.Mode.CHASE,Animal.Mode.INVESTIGATE]: navigating[id] = true
	for sound in a.trip.heard:
		if a.source==sound.id or a.position.distance_squared_to(sound.point)<sound.radius*sound.radius:
			listeners[id] = true
			break
	var when := a.trip.expires
	if not a.trip.points.is_empty():
		moving[id] = true
		var arrival := crossing(a,cell)
		if when<0 or arrival<when: when = arrival
	if a.reschedule and not a.planner.pending.has(id): when = a.sim_tick+1
	if when<0: return
	when = maxi(when,a.sim_tick+1)
	deadlines[id] = when
	if not timers.has(when): timers[when] = {}
	timers[when][id] = true

func include_cell(ids: Dictionary, cell: Vector2i) -> void:
	if cells.has(cell): ids.merge(cells[cell])

func include_area(ids: Dictionary, stream: Animal.Stream, point: Vector2, radius: float) -> void:
	var p := point+Vector2.ONE*(stream.side*.5)
	var lo := Vector2i(((p-Vector2.ONE*radius)/stream.size_m).floor())
	var hi := Vector2i(((p+Vector2.ONE*radius)/stream.size_m).floor())
	for x in range(lo.x,hi.x+1):
		for y in range(lo.y,hi.y+1):
			include_cell(ids,Vector2i(x,y))

func select_ids(stream: Animal.Stream, player: Vector3, robots: Array, sounds: Array,
		now: int, reserved: int, live: Dictionary, limit: int, pending: Dictionary) -> Array:
	# Merge IDs, not actors. Simultaneous cell, sound and timer events run once.
	var ids := active.duplicate()
	if reserved: ids[reserved] = true
	if timers.has(now): ids.merge(timers[now])
	if not cells.is_empty() and sounds!=last_sounds:
		ids.merge(listeners)
		for sound in sounds: include_area(ids,stream,sound.point,sound.radius)
		# Reject untouched spawns outside every sound sphere before allocating AI.
		# Existing actors still process expiry, travel and lost sound events.
		for id in ids.keys():
			if live[id] is Animal or id==reserved: continue
			var p: Vector3 = live[id].feet()
			var audible := false
			for sound in sounds:
				if p.distance_squared_to(Vector3(sound.point.x,sound.height,sound.point.y))<sound.radius*sound.radius:
					audible = true
					break
			if not audible: ids.erase(id)
	if needs_refresh(now,limit,player,robots):
		refresh_slots(stream,player,robots,now,live,limit,pending)
	ids.merge(selected)
	last_sounds = sounds
	var result := ids.keys()
	result.sort()
	visited = result.size()
	return result

# Re-rank at most six ticks apart while observers stand still. Hearing,
# deadlines and the movement of physical actors are still processed every tick.
func needs_refresh(now: int,limit: int,player: Vector3,robots: Array) -> bool:
	if now>=next_refresh or last_limit!=limit or active.size()!=selected.size(): return true
	if player.distance_squared_to(last_player)>.0625 or robots.size()!=last_robots.size(): return true
	for i in robots.size():
		var bot = robots[i]
		if last_robots[i].distance_squared_to(Vector3(bot.x,bot.y,bot.z))>.0625: return true
	return false

func refresh_slots(stream: Animal.Stream,player: Vector3,robots: Array,now: int,live: Dictionary,limit: int,pending: Dictionary) -> void:
	next_refresh = now+6
	last_limit = limit
	last_player = player
	last_robots.clear()
	var candidates := active.duplicate()
	# Once full, a sleeper farther than the last resident cannot win a slot.
	# Keep the robot areas independent. Pad for a crossing due on this tick.
	var radius := LOCAL_RADIUS
	if active.size()==limit:
		var farthest := 0.
		for a in active.values():
			farthest = maxf(farthest,a.feet().distance_squared_to(player))
		radius = minf(radius,sqrt(farthest)+.1)
	include_area(candidates,stream,Vector2(player.x,player.z),radius)
	for bot in robots:
		last_robots.append(Vector3(bot.x,bot.y,bot.z))
		include_area(candidates,stream,Vector2(bot.x,bot.z),4.)
	# Sort by squared distance then stable ID. A resident keeps its slot
	# unless the challenger is at least 10% closer.
	var order: Array[Vector2i] = []
	for id in candidates:
		# Waiting bodies keep their physical slots even if observers teleport.
		# Pending L0 records must not compete for new slots.
		if pending.has(id):
			if active.has(id): order.append(Vector2i(-1,id))
			continue
		var a = live[id]
		var p: Vector3 = a.feet()
		var distance := p.distance_squared_to(player)
		if distance>radius*radius: distance = INF
		for bot in last_robots:
			var d := p.distance_squared_to(bot)
			if d<=16.: distance = minf(distance,d)
		if is_finite(distance):
			order.append(Vector2i(roundi(distance*(1000 if a.offline else 810)),id))
	order.sort()
	selected.clear()
	# Small encounters can enter together. Spread larger groups over ticks.
	var wake_limit := 4 if order.size()<=4 else WAKE_PER_STEP
	var wakes := 0
	for rank in order:
		if selected.size()>=limit: break
		var id := rank.y
		if not active.has(id):
			if wakes>=wake_limit:
				next_refresh = now+1
				continue
			wakes += 1
		selected[id] = true
