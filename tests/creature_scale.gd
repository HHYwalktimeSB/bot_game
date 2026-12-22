extends SceneTree

# Headless M5 CPU benchmark. Each case uses a fresh production save in an isolated directory.
const Stream = preload("res://chunk_physics.gd")
const Geometry = preload("res://city_geometry.gd")
const Population = preload("res://house/population.gd")
const COUNTS := [4,16,100,256,1000,4000,6400,10000]
var slot := "user://m5_world/%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]

func _initialize():
	call_deferred("run")

func run():
	if DirAccess.make_dir_recursive_absolute(slot)!=OK:
		quit(1)
		return
	var sizes := [8,64]
	if OS.get_cmdline_user_args().has("--reverse"): sizes.reverse()
	for km in sizes:
		for total in COUNTS:
			for limit in ([4,16,32,64] if total==6400 else [32]):
				var stream := Stream.new()
				var ok := measure(stream,km,total,limit)
				stream.free()
				if not ok:
					push_error("M5 scale failure %d km, %d creatures, %d slots" % [km,total,limit])
					quit(1)
					return
	print("M5 scale complete")
	quit()

func measure(stream: Stream, km: int,total: int,limit: int) -> bool:
	var cfg := ConfigFile.new()
	if cfg.load("res://world.cfg")!=OK: return false
	if km==64:
		cfg.set_value("world","side_m",64000)
		cfg.set_value("world","neighbor_m",Vector2i(1000,16000))
		for tier in ["small","medium","large"]:
			cfg.set_value(tier,"count",cfg.get_value(tier,"count")*64)
	var path := slot.path_join("%d.cfg"%km)
	if cfg.save(path)!=OK: return false
	if not stream.configure_world(42,slot.path_join("%d_%d_%d"%[km,total,limit]),path): return false
	stream.housing = stream.Housing.new()
	var geo := Geometry.new(stream)
	var home: Vector2 = stream.city_layout.districts[stream.city_layout.starter].center
	var player := Vector3(home.x,0,home.y)
	if not geo.spawn_player(player): return false
	var program := FileAccess.get_file_as_bytes("res://bin/drive.wasm")
	var index := 0
	for i in 2:
		while true:
			var pos := home+Vector2(index%20*2.5-4,5+floori(index/20.)*4)
			index += 1
			var hit := geo.cast(pos,Vector2.ZERO,1.85 if i else .85)
			if not hit.ready or index>200: return false
			if hit.has("id"): continue
			if not geo.world.add_program(i+1,program,pos,false).is_empty(): return false
			if not geo.world.configure_robot(i+1,i==1): return false
			break
	var memory := OS.get_static_memory_usage()
	var start := Time.get_ticks_usec()
	var pop := Population.new()
	if not pop.start(geo,home,total,limit): return false
	geo.population = pop
	var create := Time.get_ticks_usec()-start
	var base := FileAccess.open(stream.wildlife_file(),FileAccess.READ)
	if not base: return false
	var bytes := base.get_length()
	base.close()
	var occupied := pop.spatial.cells.size()
	var target := Vector3.INF
	var peak := 0
	for cell in pop.spatial.cells:
		var group: Dictionary = pop.spatial.cells[cell]
		var point: Vector3 = pop.live[group.keys()[0]].feet()
		if group.size()>peak and point.distance_to(player)>250.:
			peak = group.size()
			target = point
	var mem := OS.get_static_memory_usage()-memory
	print("WORLD ",[km,total,limit,occupied,create,bytes,mem])
	return scenario(geo,pop,home,km,target)

func scenario(geo: Geometry,pop: Population,home: Vector2,km: int,target: Vector3) -> bool:
	var total := pop.initial_count
	if not sample(geo,pop,km,false): return false
	if total>4:
		if not target.is_finite(): return false
		# Visit the busiest remote spawn cell. Don't inject or move any animals.
		if not geo.spawn_player(target): return false
		if not sample(geo,pop,km,true): return false
	return benchmark_deaths(geo,pop,home,km)

func benchmark_deaths(geo: Geometry,pop: Population,home: Vector2,km: int) -> bool:
	var path := pop.stream.wildlife_file()
	var before := FileAccess.get_sha256(path)
	var delta := FileAccess.get_sha256(path+".delta")
	var ids := pop.spatial.active.keys()
	ids.sort()
	var victims := [ids[0]]
	for id in pop.live:
		if victims.size()>=40: break
		if id!=victims[0]: victims.append(id)
	var start := Time.get_ticks_usec()
	for id in victims:
		if pop.kill(id,"scale")!=OK: return false
	var burst := Time.get_ticks_usec()-start
	var extra := []
	for id in pop.live:
		if extra.size()==256: break
		if id not in victims: extra.append(id)
	start = Time.get_ticks_usec()
	for id in extra:
		if pop.kill(id,"second")!=OK: return false
	if pop.commit_hits()!=OK: return false
	var second := Time.get_ticks_usec()-start
	if pop.pending_hits.size()!=victims.size()+extra.size() or not pop.deaths.is_empty(): return false
	var submitted := Time.get_ticks_usec()
	var confirm_us := 0
	var peak_us := 0
	var slices := 0
	# Poll the same nonblocking callback as a frame, without including the
	# artificial harness sleep in main-thread CPU samples.
	while not pop.pending_hits.is_empty():
		var before_count := pop.deaths.size()
		var poll := Time.get_ticks_usec()
		if pop.pump_hits()!=OK: return false
		var elapsed := Time.get_ticks_usec()-poll
		var removed := pop.deaths.size()-before_count
		if removed>pop.CONFIRM_LIMIT: return false
		if removed: slices += 1
		confirm_us += elapsed
		peak_us = maxi(peak_us,elapsed)
		if Time.get_ticks_usec()-submitted>5000000: return false
		if not pop.pending_hits.is_empty(): OS.delay_msec(1)
	var latency := Time.get_ticks_usec()-submitted
	if pop.saves.pending_deaths.size()!=victims.size()+extra.size(): return false
	# Recover before the first page is submitted, using only the committed log.
	pop.saves.journal.close_log()
	var recovered := Population.new()
	recovered.stream = pop.stream
	start = Time.get_ticks_usec()
	if recovered.restore()!=OK: return false
	var replay := Time.get_ticks_usec()-start
	if recovered.deaths!=pop.deaths or recovered.live.size()!=pop.live.size(): return false
	var group := pop.live.keys().slice(0,296)
	start = Time.get_ticks_usec()
	if pop.kill_many(group,"group")!=OK or pop.commit_hits()!=OK: return false
	var grouped := Time.get_ticks_usec()-start
	if pop.flush_hits()!=OK: return false
	pop.saves.journal.close_log()
	# This synchronous harness drives the same frame callback explicitly.
	start = Time.get_ticks_usec()
	pop.saves.pump_deaths()
	var submit := Time.get_ticks_usec()-start
	if not pop.saves.death_writer.is_started() or pop.saves.flush_deaths()!=OK: return false
	var complete := Time.get_ticks_usec()-start
	if DirAccess.get_files_at(path+".deaths").size()!=1: return false
	if FileAccess.get_sha256(path)!=before or FileAccess.get_sha256(path+".delta")!=delta: return false
	# A new instance has no in-memory death history. Include its cold graph setup.
	var fresh := Population.new()
	var t := Time.get_ticks_usec()
	if not fresh.start(geo,home,pop.initial_count,pop.active_limit): return false
	var cold := Time.get_ticks_usec()-t
	if fresh.deaths!=pop.deaths or fresh.live.size()+victims.size()+extra.size()+group.size()!=pop.initial_count: return false
	for id in victims+extra+group:
		if fresh.live.has(id): return false
	print("KILLS ",[km,pop.initial_count,pop.active_limit,victims.size(),burst,extra.size(),second,cold,submit,complete,replay,group.size(),grouped,confirm_us,peak_us,latency,slices])
	return benchmark_history(pop,km)

func history_bytes(path: String,wal: String) -> int:
	var paths := []
	if FileAccess.file_exists(wal): paths.append(wal)
	for name in DirAccess.get_files_at(path+".deaths"):
		paths.append((path+".deaths").path_join(name))
	var size := 0
	for file in paths:
		var reader := FileAccess.open(file,FileAccess.READ)
		if not reader: return -1
		size += reader.get_length()
		reader.close()
	return size

func timed_recovery(pop: Population) -> int:
	var fresh := Population.new()
	fresh.stream = pop.stream
	var start := Time.get_ticks_usec()
	if fresh.restore()!=OK: return -1
	var elapsed := Time.get_ticks_usec()-start
	if fresh.deaths!=pop.deaths or fresh.live.size()!=pop.live.size(): return -1
	for id in fresh.live:
		if not pop.live.has(id): return -1
	return elapsed

func benchmark_history(pop: Population,km: int) -> bool:
	# Withhold simulated time to build an uncompacted control on the same slot.
	var path := pop.stream.wildlife_file()
	var wal := pop.saves.log_path(path,pop.saves.generation)
	var ids := pop.live.keys()
	var count := maxi(0,floori(pop.initial_count*.8)-pop.deaths.size())
	for offset in range(0,count,64):
		if pop.kill_many(ids.slice(offset,mini(offset+64,count)),"history")!=OK: return false
		if pop.flush_hits()!=OK or pop.saves.flush_deaths()!=OK: return false
	pop.saves.journal.close_log()
	var size := history_bytes(path,wal)
	var pages := DirAccess.get_files_at(path+".deaths").size()
	var before := timed_recovery(pop)
	if before<0 or size<=0: return false
	var start := Time.get_ticks_usec()
	pop.saves.maintain(path,pop.saves.merge_at)
	var submit := Time.get_ticks_usec()-start
	if not pop.saves.compactor.is_started() or pop.saves.finish_merge()!=OK: return false
	var complete := Time.get_ticks_usec()-start
	var packed := history_bytes(path,wal)
	var after := timed_recovery(pop)
	if after<0 or packed<=0 or FileAccess.file_exists(wal): return false
	if DirAccess.get_files_at(path+".deaths").size()!=1: return false
	print("HISTORY ",[km,pop.initial_count,pop.active_limit,pop.deaths.size(),pages,size,packed,before,after,submit,complete])
	return true

func sample(geo: Geometry,pop: Population,km: int,visit: bool) -> bool:
	pop.hurt_until = pop.sim_tick+1000
	pop.pulse = true
	var times := []
	var peak := 0
	var high := 0
	var visits := 0
	var locals := 0
	var moving := 0
	var save := 0
	var complete := 0
	# Check hearing independently of the spatial broad phase and wake budget.
	var audible := []
	var origin: Vector3 = geo.world.state().feet
	for id in pop.live:
		if pop.live[id] is Population.Spawn and pop.live[id].feet().distance_to(origin)<24.:
			audible.append(id)
	var expected_tick := pop.sim_tick+300
	for i in 300:
		var t := Time.get_ticks_usec()
		if not geo.advance_world({}): return false
		var elapsed := Time.get_ticks_usec()-t
		if i==0:
			if audible.size()>4 and visit and pop.spatial.active.size()>2: return false
			for id in audible:
				var actor = pop.live[id]
				if actor is Population.Spawn or (actor.offline and actor.source!=0): return false
		var n := pop.spatial.active.size()
		if n>pop.active_limit: return false
		high = maxi(n,high)
		moving = maxi(moving,pop.spatial.moving.size())
		if i<40: peak = maxi(peak,elapsed)
		if i>=40 and i<240:
			visits += pop.spatial.visited
			locals += n
			times.append(elapsed)
		if i==299:
			save = elapsed
			if pop.saves.flush()!=OK: return false
			complete = Time.get_ticks_usec()-t
	if high==0: return false
	var before := pop.census()
	var positions := {}
	for id in pop.live: positions[id] = pop.live[id].feet()
	var start := Time.get_ticks_usec()
	if pop.restore()!=OK: return false
	var reload_us := Time.get_ticks_usec()-start
	if pop.sim_tick!=expected_tick or pop.census()!=before: return false
	if pop.live.size()!=pop.initial_count or pop.live.size()!=positions.size(): return false
	for id in pop.live:
		if pop.live[id].feet()!=positions[id]: return false
	times.sort()
	print("ROW ",[km,pop.initial_count,pop.active_limit,int(visit),locals/200.,high,visits/200.,moving,
		times.reduce(func(x,y): return x+y,0)/200.,times[189],times[197],peak,save,complete,reload_us])
	return true
