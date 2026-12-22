extends SceneTree
const Scene = preload("res://exploration.tscn")
var slot := "user://m5_population/%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
var demo
var pop

func _initialize():
	call_deferred("run")

func open_world(count := 4) -> bool:
	demo = Scene.instantiate()
	demo.visuals = true
	demo.creature_count = count
	demo.save_slot = slot
	root.add_child(demo)
	demo.set_process(false)
	pop = demo.wildlife
	return not demo.done and pop != null

func run():
	var ok := open_world() and check_bad_save() and verify() and check_legacy()
	demo.free()
	print("M5 population ",ok)
	quit(0 if ok else 1)

func check_bad_save() -> bool:
	var original: Dictionary = pop.live.duplicate()
	var data = FileAccess.open(demo.stream.wildlife_file(),FileAccess.READ).get_var(false)
	data.live[3].id = data.live[0].id
	var file := FileAccess.open(demo.stream.wildlife_file(true),FileAccess.WRITE)
	file.store_var(data)
	file.close()
	if pop.restore(true)!=ERR_FILE_CORRUPT or pop.live!=original: return false
	print("duplicate ID rejected without changing actors")
	return true

func check_legacy() -> bool:
	demo.free()
	slot += "_legacy"
	if not open_world(1): return false
	var row: Dictionary = pop.live[1].snapshot()
	row.merge({"format":1,"destination":Vector3.INF,"beacon":false,"pulse":false})
	var path: String = demo.stream.wildlife_file()
	demo.free()
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_var(row)
	file.close()
	if not open_world(4) or pop.initial_count!=1 or pop.live.keys()!=[1]: return false
	if pop.live[1].position!=row.position: return false
	# Exercise the in-game test action and view cleanup on a local death.
	if not demo.geo.spawn_player(pop.live[1].feet()): return false
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_DELETE
	key.shift_pressed = true
	demo._unhandled_key_input(key)
	if not pop.pending_hits.has(1) or pop.flush_hits()!=OK: return false
	demo.after_world_step()
	if not pop.live.is_empty() or not demo.creature_views.is_empty(): return false
	print("legacy save and local death OK")
	return true

func conserved() -> bool:
	var counts: Dictionary = pop.census()
	if counts.initial!=4 or counts.active+counts.idle+counts.travelling+counts.dead!=4: return false
	for id in range(1,5):
		if pop.live.has(id)==pop.deaths.has(id): return false
		if pop.live.has(id):
			var a = pop.live[id]
			if a.creature_id!=id or a.sim_tick!=pop.sim_tick: return false
			if a.offline and not a.resident.is_empty(): return false
	return true

func move_player(offset: float) -> bool:
	if not demo.geo.spawn_player(Vector3(demo.home.x+offset,0,demo.home.y)): return false
	demo.capture()
	demo.display_frame(1.)
	demo.after_world_step()
	return not demo.done and conserved()

func verify() -> bool:
	if not conserved() or demo.creature_views.size()!=4: return false
	pop.pulse = true
	demo.after_world_step()
	for a in pop.live.values():
		if a.source!=0 or a.mode!=a.Mode.INVESTIGATE: return false
	for i in 4:
		if not move_player(256.) or pop.census().active!=0 or not demo.creature_views.is_empty(): return false
		if not move_player(0.) or pop.census().active!=4 or demo.creature_views.size()!=4: return false
	print("shared pulse and repeated streaming OK")
	if not move_player(256.): return false
	var cells := {}
	for id in pop.live: cells[id] = demo.stream.cell_at(pop.live[id].feet())
	for lot in demo.stream.city_layout.generator.buildings(Rect2(demo.home,Vector2.ZERO).grow(105.)):
		if not demo.stream.housing.eligible(lot,demo.stream.edits): continue
		var room: Vector3 = demo.stream.housing.District.house_transform(lot)*Vector3(6,3.2,-6)
		if room.x<demo.home.x-75. and room.distance_to(pop.live[1].feet())<110.:
			pop.destination = room
			break
	if not pop.destination.is_finite(): return false
	demo.after_world_step()
	# Hearing is immediate, route construction is spread over subsequent ticks.
	for a in pop.live.values():
		if a.source!=pop.DISTRICT_BEACON: return false
	if pop.planner.pending.is_empty(): return false
	for i in 8:
		if pop.planner.pending.is_empty(): break
		demo.after_world_step()
	var arrivals := {}
	for id in pop.live:
		var a = pop.live[id]
		print("trip ",id," ",a.feet()," -> ",pop.destination," ETA ",a.trip.due)
		if a.source!=pop.DISTRICT_BEACON or a.trip.due<=pop.sim_tick: return false
		arrivals[id] = a.trip.due
	if pop.census().travelling!=4 or arrivals.values().min()==arrivals.values().max(): return false
	if pop.checkpoint(true)!=OK: return false
	for i in 50: demo.after_world_step()
	var victim = pop.live[2]
	if pop.kill(2,"test")!=OK or pop.kill(2,"again")!=ERR_ALREADY_IN_USE or pop.flush_hits()!=OK: return false
	if not victim.trip.points.is_empty() or not conserved(): return false
	if pop.spatial.locations.has(2) or pop.spatial.deadlines.has(2): return false
	var death: Dictionary = pop.deaths[2]
	if pop.saves.flush_deaths()!=OK: return false
	var recovered = pop.get_script().new()
	if not recovered.start(demo.geo,demo.home,4): return false
	if recovered.deaths.get(2)!=death or recovered.live.size()!=3: return false
	demo.stream.tree_exiting.disconnect(recovered.autosave)
	demo.stream.geometry_changed.disconnect(recovered.invalidate)
	for i in 3:
		if pop.restore(true)!=OK or pop.deaths.get(2)!=death or not conserved(): return false
		if pop.census().travelling!=3: return false
	print("death overrides earlier manual save OK")
	var stop: int = arrivals.values().max()+5
	while pop.sim_tick < stop:
		demo.after_world_step()
		if not conserved(): return false
		for id in pop.live:
			var a = pop.live[id]
			if a.trip.holding!=(pop.sim_tick>=arrivals[id]): return false
	for id in pop.live:
		var p: Vector3 = pop.live[id].feet()
		if p.distance_to(pop.destination)>.15 or demo.stream.cell_at(p)==cells[id]: return false
	print("distinct arrivals across cells OK")
	demo.free()
	if not open_world(8) or not conserved() or pop.deaths.get(2)!=death: return false
	if not move_player(0.): return false
	for id in pop.live.keys():
		if pop.kill(id,"cleared")!=OK: return false
	demo.free()
	if not open_world() or not conserved() or not pop.live.is_empty(): return false
	if pop.restore(true)!=OK or not pop.live.is_empty() or not conserved(): return false
	if not move_player(256.) or not move_player(0.) or not demo.creature_views.is_empty(): return false
	print("empty population survived restart and old save OK")
	return true
