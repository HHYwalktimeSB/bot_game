extends SceneTree

const Scene = preload("res://exploration.tscn")
var demo
var slot := "user://m5_wal/%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]

func _initialize():
	call_deferred("run")

func open_world():
	demo = Scene.instantiate()
	demo.save_slot = slot
	demo.creature_count = 128
	root.add_child(demo)
	demo.set_process(false)
	return demo.wildlife

func run():
	var args := OS.get_cmdline_user_args()
	if args.size()==2 and args[1] in ["queued","durable","confirmed"] and args[0].get_base_dir()=="user://m5_wal" and not DirAccess.dir_exists_absolute(args[0]):
		slot = args[0]
		var child = open_world()
		if child.checkpoint(true)!=OK or child.kill(1,"early")!=OK or child.kill_many([31,33,128],"group")!=OK:
			quit(2)
			return
		# Only the test child terminates itself, before any frame or exit callback.
		if args[1]=="queued" and child.pending_hits.size()==4 and child.deaths.is_empty():
			OS.kill(OS.get_process_id())
		if child.commit_hits()!=OK:
			quit(4)
			return
		while child.journal_thread.is_alive(): OS.delay_msec(1)
		# Crash after durable append but BEFORE the main thread sees its result.
		if args[1]=="durable" and child.pending_hits.size()==4 and child.deaths.is_empty():
			OS.kill(OS.get_process_id())
		if args[1]=="confirmed" and child.pump_hits()==OK and child.deaths.size()==4:
			OS.kill(OS.get_process_id())
		quit(3)
		return
	var output := []
	var prefix := slot
	var ok := true
	for stage in ["queued","durable","confirmed"]:
		slot = prefix+"_"+stage
		OS.execute(OS.get_executable_path(),["--headless","--path",ProjectSettings.globalize_path("res://"),
			"--script","res://tests/creature_journal.gd","--",slot,stage],output,true)
		var pop = open_world()
		if stage=="queued":
			ok = pop.live.size()==128 and pop.deaths.is_empty() and FileAccess.file_exists(pop.stream.wildlife_file(true))
		else:
			ok = verify(pop)
		demo.free()
		print(stage," ",ok)
		if not ok: break
	print("M5 journal recovery ",ok)
	if not ok: print(output)
	quit(0 if ok else 1)

func verify(pop) -> bool:
	var path: String = pop.stream.wildlife_file()
	var log_name: String = pop.saves.log_path(path,pop.saves.generation)
	if not FileAccess.file_exists(log_name) or DirAccess.dir_exists_absolute(path+".deaths"): return false
	if pop.live.size()!=124 or pop.deaths.size()!=4 or pop.deaths[1].cause!="early": return false
	if pop.restore(true)!=OK or pop.live.has(128): return false
	var bytes := FileAccess.get_file_as_bytes(log_name)
	# Simulate a third append interrupted after its header and part of the body.
	var file := FileAccess.open(log_name,FileAccess.READ_WRITE)
	file.seek_end()
	file.store_buffer(bytes.slice(0,17))
	file.close()
	if pop.restore()!=OK or FileAccess.get_file_as_bytes(log_name)!=bytes: return false
	if pop.kill(7,"continued")!=OK or pop.restore()!=OK or pop.live.size()!=123: return false
	var original := FileAccess.get_file_as_bytes(log_name)
	file = FileAccess.open(log_name,FileAccess.READ_WRITE)
	file.seek(12)
	file.store_8(original[12]^1)
	file.close()
	if pop.restore()!=ERR_FILE_CORRUPT or pop.live.size()!=123: return false
	file = FileAccess.open(log_name,FileAccess.WRITE)
	file.store_buffer(original)
	file.close()
	if pop.checkpoint()!=OK or FileAccess.file_exists(log_name): return false
	var next: String = pop.saves.log_path(path,pop.saves.generation)
	if DirAccess.make_dir_recursive_absolute(next)!=OK: return false
	if pop.request_kill(9,"blocked")!=OK or pop.request_kill(10,"blocked")!=OK: return false
	if pop.commit_hits()!=OK or pop.flush_hits()==OK or not pop.live.has(9) or not pop.live.has(10) or pop.deaths.size()!=5: return false
	if DirAccess.remove_absolute(next)!=OK or pop.restore()!=OK: return false
	if pop.request_kill(9,"retry")!=OK or pop.request_kill(9,"duplicate")!=OK: return false
	if pop.request_kill(10,"other")!=OK or not pop.live.has(9): return false
	pop.combat(demo.geo.world,demo.geo.world.state().feet)
	return pop.restore()==OK and pop.deaths.size()==7 and pop.deaths[9].cause=="retry" and pop.deaths[10].cause=="other"
