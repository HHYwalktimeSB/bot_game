extends SceneTree

const Animal = preload("res://house/stream_creature.gd")
const Scene = preload("res://exploration.tscn")

func _initialize():
	call_deferred("run")

func run():
	var demo = Scene.instantiate()
	demo.creature_count = 96
	demo.save_slot = "user://m5_pages/%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
	root.add_child(demo)
	demo.set_process(false)
	var ok := await verify(demo.wildlife)
	demo.free()
	print("M5 death pages ",ok)
	quit(0 if ok else 1)

func verify(pop) -> bool:
	var dir: String = pop.stream.wildlife_file()+".deaths/"
	# Build a legacy detailed save, including one damaged sleeper.
	for id in range(5,97): pop.materialize(id)
	pop.live[96].hp = 20
	if pop.checkpoint(true)!=OK: return false
	var manual: String = pop.stream.wildlife_file(true)
	var legacy := FileAccess.open(manual,FileAccess.READ)
	var data: Dictionary = legacy.get_var(false)
	legacy.close()
	data.format = 2
	data.erase("spawn_ids")
	data.erase("spawn_points")
	if pop.saves.atomic_write(manual,data)!=OK or pop.restore(true)!=OK: return false
	if pop.live[95] is Animal or pop.live[96].hp!=20: return false
	if pop.checkpoint()!=OK or pop.checkpoint(true)!=OK: return false
	for id in [32,33,64,65]:
		if pop.kill(id,"page")!=OK or pop.kill(id,"duplicate")==OK: return false
	if pop.flush_hits()!=OK: return false
	if pop.saves.pending_deaths.size()!=4 or pop.saves.death_writer.is_started(): return false
	await process_frame
	if not pop.saves.death_writer.is_started(): return false
	if pop.saves.flush_deaths()!=OK or DirAccess.get_files_at(dir).size()!=1: return false
	var page := dir+"batch_0.bin"
	var old := FileAccess.get_file_as_bytes(page)
	if pop.saves.atomic_write(page,{"generation":pop.saves.generation,"records":[]})!=OK: return false
	var survivor = pop.live[1]
	if pop.restore()!=ERR_FILE_CORRUPT or pop.live[1]!=survivor: return false
	var file := FileAccess.open(page,FileAccess.WRITE)
	file.store_buffer(old)
	file.close()
	if pop.restore()!=OK or pop.restore(true)!=OK or pop.live.size()!=92: return false
	if pop.kill_many([5,5],"duplicate")==OK or pop.kill_many([5,32],"dead")==OK: return false
	if DirAccess.make_dir_recursive_absolute(dir+"batch_1.bin.tmp")!=OK: return false
	if pop.kill_many([5,36,71],"blast")!=OK or pop.flush_hits()!=OK: return false
	pop.saves.pump_deaths()
	if pop.kill(37,"after")!=OK or pop.flush_hits()!=OK or pop.live.size()!=88: return false
	if pop.restore()==OK or pop.saves.pending_deaths.size()!=4: return false
	if DirAccess.remove_absolute(dir+"batch_1.bin.tmp")!=OK: return false
	if pop.restore()!=OK or pop.restore(true)!=OK or pop.live.size()!=88: return false
	if pop.checkpoint()!=OK or not DirAccess.get_files_at(dir).is_empty(): return false
	if pop.saves.atomic_write(page,{"generation":"obsolete","records":[]})!=OK: return false
	if pop.restore()!=OK or pop.deaths.size()!=8 or pop.live.size()!=88: return false
	# Old numeric pages must coexist with new single-kill batches.
	var point: Vector3 = pop.live[8].feet()
	var legacy_death := {"id":8,"feet":point,"cell":pop.stream.cell_at(point),"cause":"legacy","tick":0}
	if pop.saves.atomic_write(dir+"0.bin",{"generation":pop.saves.generation,"records":[legacy_death]})!=OK: return false
	if pop.restore()!=OK or pop.live.has(8): return false
	if pop.kill(9,"first")!=OK or pop.commit_hits()!=OK: return false
	if pop.kill(10,"second")!=OK or pop.kill_many([11,12],"second")!=OK: return false
	for frame in 180:
		# Fixed-FPS headless frames can outrun the background filesystem.
		OS.delay_msec(1)
		await process_frame
		if pop.pending_hits.is_empty() and not process_frame.is_connected(pop.saves.pump_deaths): break
	if not pop.pending_hits.is_empty() or process_frame.is_connected(pop.saves.pump_deaths): return false
	if pop.restore()!=OK or pop.deaths.size()!=13: return false
	# Checkpoint joins a running writer and also commits not-yet-submitted IDs.
	if pop.kill(13,"running")!=OK: return false
	if pop.commit_hits()!=OK: return false
	if pop.kill(14,"queued")!=OK or pop.checkpoint()!=OK: return false
	if not DirAccess.get_files_at(dir).is_empty() or pop.saves.death_writer.is_started(): return false
	var fresh = pop.get_script().new()
	fresh.stream = pop.stream
	return fresh.restore()==OK and fresh.deaths==pop.deaths and fresh.live.size()==81
