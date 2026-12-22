extends "res://tests/creature_scale.gd"

func run():
	if DirAccess.make_dir_recursive_absolute(slot)!=OK:
		quit(1)
		return
	var sizes := [8,64]
	var args := OS.get_cmdline_user_args()
	if args.has("--cluster"): sizes = [64]
	if args.has("--reverse"): sizes.reverse()
	for km in sizes:
		for total in [10000,25000,50000,100000]:
			if args.has("--cluster") and total!=100000: continue
			if args.has("--quick") and total not in [10000,100000]: continue
			for limit in ([32,128,256] if total==100000 and not args.has("--quick") else [32]):
				var stream := Stream.new()
				var ok := measure(stream,km,total,limit)
				stream.free()
				if not ok:
					push_error("Crowd failure %d %d %d"%[km,total,limit])
					quit(1)
					return
	print("Crowd complete")
	quit()

# Optional artificial hotspot for the sparse 64 km map. Reassign existing
# dormant IDs to validated positions, then load through the normal save path.
func concentrate(pop: Population,target: Vector3) -> bool:
	var spawns := Population.Spawns.new(pop.stream)
	var available := []
	for id in pop.live:
		var actor = pop.live[id]
		if actor.feet().distance_to(target)<152.:
			if not spawns.reserve(actor.position): return false
		elif actor is Population.Spawn and available.size()<512:
			available.append(id)
	if available.size()!=512: return false
	var center := Vector2(target.x,target.z)
	for i in 10000:
		var point := center+Vector2.from_angle(i*2.399963)*(8.+float(i%73))
		if not spawns.clear(point): continue
		pop.live[available.pop_back()].position = point
		if available.is_empty(): return pop.checkpoint()==OK
	return false

func scenario(geo: Geometry,pop: Population,_home: Vector2,km: int,target: Vector3) -> bool:
	if not target.is_finite() or not geo.spawn_player(target): return false
	if OS.get_cmdline_user_args().has("--cluster") and not concentrate(pop,target): return false
	var t := Time.get_ticks_usec()
	if pop.restore()!=OK: return false
	var reload_us := Time.get_ticks_usec()-t
	var expected := {}
	for id in pop.live:
		if pop.live[id].feet().distance_to(target)<150.: expected[id] = true
	var mem := OS.get_static_memory_usage()
	pop.hurt_until = 99999
	pop.destination = target
	var times := []
	var first := 0
	var peak := 0
	var high := 0
	var queued := 0
	var travelling := 0
	var over := 0
	var original := {}
	var drained := -1
	var sum := 0
	var started := {}
	var peak_shared := 0
	var min_budget := 40
	var max_budget := 0
	for tick in range(1,301):
		t = Time.get_ticks_usec()
		if not geo.advance_world({}): return false
		var us := Time.get_ticks_usec()-t
		if tick==1:
			first = us
			original = pop.planner.pending.duplicate()
		if tick<=40: peak = maxi(peak,us)
		if us>16667: over += 1
		times.append(us)
		sum += us
		for id in pop.planner.served: original.erase(id)
		peak_shared = maxi(peak_shared,pop.planner.shared.size())
		min_budget = mini(min_budget,pop.planner.quota)
		max_budget = maxi(max_budget,pop.planner.quota)
		for id in pop.spatial.moving: started[id] = true
		if (original.is_empty() or pop.planner.pending.is_empty()) and drained<0: drained = tick
		high = maxi(high,pop.spatial.active.size())
		queued = maxi(queued,pop.planner.pending.size())
		travelling = maxi(travelling,pop.spatial.moving.size())
		if high>pop.active_limit: return false
	if pop.saves.flush()!=OK: return false
	for id in expected:
		if pop.live[id] is Population.Spawn and not pop.waiting.has(id): return false
	var memory_delta := OS.get_static_memory_usage()-mem
	var shared_total := pop.planner.shared_total
	var flow_total := pop.planner.flow_total
	var pending := pop.planner.pending.keys()
	var waiting := pop.waiting.duplicate()
	t = Time.get_ticks_usec()
	if pop.restore()!=OK: return false
	var loaded_us := Time.get_ticks_usec()-t
	if pending!=pop.planner.pending.keys() or pop.waiting!=waiting: return false
	if not waiting.is_empty():
		pop.destination = Vector3.INF
		if not geo.advance_world({}): return false
		for id in pop.waiting:
			if pop.waiting[id][1]!=pop.sim_tick+600: return false
	times.sort()
	print("CROWD ",[km,pop.initial_count,pop.active_limit,expected.size(),high,first,peak,sum/300.,times[284],times[-1],over,queued,pending.size(),drained,travelling,reload_us,memory_delta,waiting.size(),loaded_us,shared_total,flow_total,peak_shared,started.size(),min_budget,max_budget])
	return true
