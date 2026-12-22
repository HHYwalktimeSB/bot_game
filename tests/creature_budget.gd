extends SceneTree

const Scene = preload("res://exploration.tscn")
var slot := "user://m5_budget/%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
var demo
var pop

func _initialize():
	call_deferred("run")

func open_world(total: int, limit: int) -> bool:
	demo = Scene.instantiate()
	demo.creature_count = total
	demo.creature_active_limit = limit
	demo.save_slot = slot
	root.add_child(demo)
	demo.set_process(false)
	pop = demo.wildlife
	return not demo.done and pop!=null and pop.census().active<=limit

func run():
	var ok := open_world(256,2) and verify()
	demo.free()
	print("M5 budget ",ok)
	quit(0 if ok else 1)

func tick() -> bool:
	if not demo.geo.advance_world({}): return false
	demo.after_world_step()
	var counts: Dictionary = pop.census()
	return counts.active<=pop.active_limit and counts.active+counts.idle+counts.travelling+counts.dead==256

func verify() -> bool:
	if pop.live.size()!=256 or pop.spatial.cells.size()<20: return false
	pop.pulse = true
	if not tick(): return false
	for id in range(1,5):
		if pop.live[id].source!=0: return false
	if pop.census().active!=2 or pop.census().travelling==0 and pop.planner.pending.is_empty(): return false
	var id := 256
	var target: Vector3 = pop.live[id].feet()
	if not demo.geo.spawn_player(target) or not tick(): return false
	if not pop.spatial.active.has(id) or not pop.live[1].offline: return false
	if pop.checkpoint(true)!=OK or pop.kill(id,"budget")!=OK: return false
	if not demo.geo.spawn_player(Vector3(demo.home.x,0,demo.home.y)) or not tick(): return false
	if not pop.spatial.active.has(id) or not pop.pending_hits.has(id): return false
	if pop.restore(true)!=OK or pop.live.has(id) or not tick(): return false
	demo.free()
	if not open_world(4,1): return false
	if pop.initial_count!=256 or pop.live.size()!=255 or pop.live.has(id): return false
	if not demo.geo.spawn_player(Vector3(demo.home.x,0,demo.home.y)): return false
	for i in 305:
		if not tick(): return false
	if pop.restore()!=OK or pop.live.has(id) or pop.census().active!=1: return false
	print("real spawns, overflow hearing, high ID, death and budget change OK")
	return true
