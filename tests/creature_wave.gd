extends "res://tests/creature_scale.gd"

func run():
	var stream := Stream.new()
	var ok := DirAccess.make_dir_recursive_absolute(slot)==OK and measure(stream,8,10000,32)
	stream.free()
	print("M5 wave ",ok)
	quit(0 if ok else 1)

func scenario(geo: Geometry,pop: Population,_home: Vector2,_km: int,target: Vector3) -> bool:
	if not geo.spawn_player(target): return false
	pop.destination = target
	for i in 4:
		if not geo.advance_world({}): return false
	var count := pop.waiting.size()
	if count<100: return false
	pop.pulse = true
	if not geo.advance_world({}) or pop.waiting.size()<count/2: return false
	var queue := pop.planner.pending.keys()
	var local := pop.planner.prefer_local
	var waiting := pop.waiting.duplicate()
	pop.destination = Vector3.INF
	if pop.checkpoint(true)!=OK or not geo.advance_world({}): return false
	if pop.restore(true)!=OK or pop.waiting!=waiting or pop.planner.pending.keys()!=queue: return false
	if pop.planner.prefer_local!=local or not geo.advance_world({}): return false
	for id in pop.waiting:
		if pop.waiting[id][1]!=pop.sim_tick+600: return false
	var planner := preload("res://house/creature_planner.gd").new()
	for id in range(1,81): planner.pending[id] = true
	planner.prefer_local = false
	planner.begin({80:true})
	if planner.reserved!=80: return false
	planner.begin({79:true})
	return planner.reserved==1
