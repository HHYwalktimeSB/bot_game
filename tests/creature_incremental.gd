extends SceneTree
const Scene = preload("res://exploration.tscn")
var demo = Scene.instantiate()
var pop

func _initialize():
	call_deferred("run")

func run():
	demo.creature_count = 4
	demo.save_slot = "user://m5_delta/%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
	root.add_child(demo)
	demo.set_process(false)
	pop = demo.wildlife
	var ok: bool = not demo.done and verify()
	demo.free()
	print("M5 incremental ",ok)
	quit(0 if ok else 1)

func step(n: int) -> bool:
	for i in n:
		if not pop.simulate(demo.geo.world): return false
	return true

func verify() -> bool:
	if not demo.geo.spawn_player(Vector3(demo.home.x+256,0,demo.home.y)): return false
	if not step(299): return false
	pop.choose_house()
	var start := Time.get_ticks_usec()
	if not step(1): return false
	print("L0 first plan and save us ",Time.get_ticks_usec()-start)
	var queue: Array = pop.planner.pending.keys()
	if queue.size()!=3 or pop.census().travelling!=1: return false
	if not step(6) or pop.census().travelling!=4: return false
	var arrivals := {}
	for id in pop.live: arrivals[id] = pop.live[id].trip.due
	if pop.restore()!=OK or pop.sim_tick!=300 or pop.planner.pending.keys()!=queue: return false
	if not step(6): return false
	for id in pop.live:
		if pop.live[id].trip.due!=arrivals[id]: return false
	print("queued sound restored and deterministic")
	if not step(294) or pop.sim_tick!=600: return false
	var positions := {}
	for id in pop.live: positions[id] = pop.live[id].feet()
	if pop.restore()!=OK or pop.sim_tick!=600: return false
	for id in pop.live:
		if pop.live[id].feet()!=positions[id]: return false
	if not step(300) or pop.saves.last_count!=0: return false
	var p: Vector3 = pop.live[1].feet()
	if pop.restore()!=OK or pop.sim_tick!=900 or pop.live[1].feet()!=p: return false
	print("clock-only save restored in-flight positions")
	if pop.checkpoint(true)!=OK or not step(300): return false
	if pop.kill(2,"test")!=OK or pop.restore(true)!=OK: return false
	if pop.live.has(2) or not pop.deaths.has(2): return false
	if not step(300) or pop.restore()!=OK or pop.live.has(2): return false
	print("pending write and older manual save preserve death")
	return true
