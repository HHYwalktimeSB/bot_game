extends SceneTree

const Scene = preload("res://exploration.tscn")

func _initialize():
	call_deferred("run")

func run():
	var demo = Scene.instantiate()
	demo.creature_count = 1280
	demo.save_slot = "user://m5_merge/%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]
	root.add_child(demo)
	demo.set_process(false)
	var ok := verify(demo.wildlife,demo.geo.world)
	demo.free()
	print("M5 incremental compaction ",ok)
	quit(0 if ok else 1)

func recover(pop):
	var fresh = pop.get_script().new()
	fresh.stream = pop.stream
	if fresh.restore()!=OK or fresh.deaths!=pop.deaths or fresh.live.keys()!=pop.live.keys(): return null
	return fresh

func write_bytes(path: String,data: PackedByteArray) -> void:
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_buffer(data)
	file.close()

func verify(pop,world) -> bool:
	var saves = pop.saves
	var path: String = pop.stream.wildlife_file()
	var wal: String = saves.log_path(path,saves.generation)
	var dir := path+".deaths"
	if pop.checkpoint(true)!=OK: return false
	if pop.kill_many(range(1,513),"wave")!=OK or pop.flush_hits()!=OK: return false
	if saves.flush_deaths()!=OK: return false
	saves.journal.close_log()
	var old := FileAccess.get_file_as_bytes(wal)
	var page := dir+"/batch_0.bin"
	var batch := FileAccess.get_file_as_bytes(page)
	# A blocked temporary target must leave both original sources usable.
	var payload: PackedByteArray = saves.encode_tail(saves.tail).compress(FileAccess.COMPRESSION_ZSTD)
	var name: String = saves.segment_prefix(saves.generation)+saves.digest(payload).hex_encode()+".zst.tmp"
	if DirAccess.make_dir_recursive_absolute(dir.path_join(name))!=OK: return false
	if saves.compact_tail(path,saves.generation,saves.tail)==OK: return false
	if FileAccess.get_file_as_bytes(wal)!=old or FileAccess.get_file_as_bytes(page)!=batch: return false
	if DirAccess.remove_absolute(dir.path_join(name))!=OK or recover(pop)==null: return false
	pop.sim_tick = 59
	if not pop.simulate(world): return false
	if not saves.compactor.is_started(): return false
	# A new request must wait for the old journal to be retired.
	if pop.kill(513,"during")!=OK or pop.commit_hits()!=OK: return false
	if saves.finish_merge()!=OK or pop.flush_hits()!=OK: return false
	saves.journal.close_log()
	if recover(pop)==null: return false
	var segments := DirAccess.get_files_at(dir)
	if segments.size()!=1 or not segments[0].ends_with(".zst"): return false
	var first := dir.path_join(segments[0])
	var hash_before := FileAccess.get_sha256(first)
	# Recreate the crash window with both committed segment and old sources.
	var newer := FileAccess.get_file_as_bytes(wal)
	old.append_array(newer)
	write_bytes(wal,old)
	write_bytes(page,batch)
	if recover(pop)==null: return false
	write_bytes(wal,newer)
	if DirAccess.remove_absolute(page)!=OK: return false
	if saves.flush_deaths()!=OK: return false
	saves.maintain(path,saves.merge_at-1)
	if saves.compactor.is_started(): return false
	saves.maintain(path,saves.merge_at)
	if not saves.compactor.is_started() or saves.finish_merge()!=OK: return false
	if FileAccess.get_sha256(first)!=hash_before or DirAccess.get_files_at(dir).size()!=2: return false
	if FileAccess.file_exists(wal) or recover(pop)==null: return false
	if pop.kill(514,"trickle")!=OK or pop.flush_hits()!=OK: return false
	saves.maintain(path,saves.merge_at)
	if not saves.compactor.is_started() or saves.finish_merge()!=OK: return false
	if DirAccess.get_files_at(dir).size()!=2 or recover(pop)==null: return false
		# Page count should trigger even well below the record limit. Roll the
	# partial segment into a sealed one without rewriting the first wave.
	for id in range(515,547):
		if pop.kill(id,"page")!=OK or pop.flush_hits()!=OK or saves.flush_deaths()!=OK: return false
	saves.maintain(path,saves.retry_merge)
	if not saves.compactor.is_started() or saves.finish_merge()!=OK: return false
	if DirAccess.get_files_at(dir).size()!=2 or recover(pop)==null: return false
	if pop.kill_many(range(547,1025),"seal")!=OK or pop.flush_hits()!=OK: return false
	saves.maintain(path,saves.merge_at)
	if not saves.compactor.is_started() or saves.finish_merge()!=OK: return false
	if FileAccess.get_sha256(first)!=hash_before or DirAccess.get_files_at(dir).size()!=2: return false
	for segment in DirAccess.get_files_at(dir):
		if segment.ends_with("open.zst"): return false
	if recover(pop)==null or pop.restore(true)!=OK or pop.live.size()!=256: return false
	var bytes := FileAccess.get_file_as_bytes(first)
	var damaged := bytes.duplicate()
	damaged[damaged.size()/2] ^= 1
	write_bytes(first,damaged)
	if pop.restore()!=ERR_FILE_CORRUPT or pop.live.size()!=256: return false
	write_bytes(first,bytes)
	if pop.checkpoint()!=OK or not DirAccess.get_files_at(dir).is_empty(): return false
	return recover(pop)!=null
