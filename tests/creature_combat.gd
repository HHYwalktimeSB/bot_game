extends SceneTree
const Scene = preload("res://exploration.tscn")
var demo = Scene.instantiate()
var pop
var center: Vector3

func _initialize():
	call_deferred("run")

func run():
	demo.creature_count = 4
	demo.save_slot = "user://m5_combat/%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
	demo.visuals = true
	root.add_child(demo)
	demo.set_process(false)
	pop = demo.wildlife
	center = demo.geo.world.state().feet
	var ok: bool = not demo.done and crowd() and contact() and fight()
	print("M5 combat ",ok)
	demo.free()
	quit(0 if ok else 1)

func place(a, offset: Vector2) -> bool:
	a.position = demo.home+offset
	a.elevation = 0.
	a.planned = Vector3.INF
	a.strike_at = 0
	a.ready_at = 0
	return a.prepare_step() and a.spawn_walker()

func crowd() -> bool:
	for id in pop.live:
		if not place(pop.live[id],Vector2(1.4+id*1.05,0)): return false
	var spread := 0.
	for i in 240:
		demo.after_world_step()
		for a in pop.live.values():
			if a.offline or a.mode!=a.Mode.CHASE: return false
			spread = maxf(spread,absf(a.position.y-demo.home.y))
			for b in pop.live.values():
				if b!=a and b.position.distance_to(a.position)<.8: return false
	print("crowd spread ",spread," distances ",pop.live.values().map(func(a): return a.feet().distance_to(center)))
	if spread<.6 or pop.player_hp>=pop.PLAYER_HP: return false
	if pop.kill_many([2,3,4],"test")!=OK or pop.flush_hits()!=OK: return false
	return true

func press(key: Key):
	var event := InputEventKey.new()
	event.keycode = key
	event.pressed = true
	demo._unhandled_key_input(event)

func contact() -> bool:
	var a = pop.live[1]
	if not place(a,Vector2(.82,0)): return false
	var start: int = pop.sim_tick
	if demo.geo.advance_world({"pack":-1}) or pop.sim_tick!=start: return false
	for i in 40:
		var cmd := {} if i<20 else {"move":Vector2.RIGHT,"shove":true}
		if not demo.geo.advance_world(cmd): return false
		demo.after_world_step()
		var feet: Vector3 = demo.geo.world.state().feet
		if a.feet().distance_to(feet)<.72 or a.walker.state().feet != a.feet(): return false
		if i==19 and feet.x>=center.x-.1: return false
	if a.position.x<demo.home.x+1.3 or pop.sim_tick!=start+40: return false
	print("joint bite lunge and player shove OK")
	return demo.geo.spawn_player(center)

func fight() -> bool:
	var a = pop.live[1]
	if not place(a,Vector2(1,0)): return false
	pop.player_hp = pop.PLAYER_HP
	pop.hurt_until = 0
	if pop.melee_clear(demo.geo.world,center+Vector3.UP*3.2,a,5.): return false
	demo.after_world_step()
	if not demo.geo.spawn_player(center+Vector3.LEFT*2.): return false
	for i in pop.WINDUP: demo.after_world_step()
	if pop.player_hp!=100 or a.strike_at!=0: return false
	if not demo.geo.spawn_player(center): return false
	a.ready_at = 0
	demo.after_world_step()
	if a.strike_at!=pop.sim_tick+pop.WINDUP: return false
	var due: int = a.strike_at
	if pop.checkpoint(true)!=OK: return false
	for i in 3: demo.after_world_step()
	if pop.restore(true)!=OK: return false
	a = pop.live[1]
	if a.strike_at!=due: return false
	for i in pop.WINDUP-1: demo.after_world_step()
	if pop.player_hp!=100: return false
	# Interrupt the swing by closing a wall between attacker and target.
	if not demo.geo.world.add_wall(9090909,Rect2(demo.home+Vector2(.42,-1),Vector2(.08,2)),0,3): return false
	press(KEY_F)
	demo.after_world_step()
	if pop.player_hp!=100 or a.hp!=a.MAX_HP: return false
	if not demo.geo.world.remove_wall(9090909): return false
	for i in pop.BITE_RECOVERY+pop.WINDUP: demo.after_world_step()
	if pop.player_hp!=92: return false
	for i in 30: demo.after_world_step()
	if pop.player_hp!=92: return false
	print("windup, wall and cooldown OK")
	press(KEY_F)
	demo.after_world_step()
	if a.hp!=20 or pop.checkpoint(true)!=OK: return false
	press(KEY_F)
	demo.after_world_step()
	if not pop.live.has(1): return false
	for i in 24: demo.after_world_step()
	if pop.restore(true)!=OK or pop.live[1].hp!=20: return false
	pop.player_hp = 8
	for i in 100:
		demo.after_world_step()
		if pop.player_hp==0: break
	if pop.player_hp!=0: return false
	press(KEY_R)
	if pop.player_hp!=100: return false
	press(KEY_F)
	demo.after_world_step()
	if not pop.live.has(1) or not pop.pending_hits.has(1) or pop.deaths.has(1): return false
	if not demo.geo.advance_world({}) or pop.flush_hits()!=OK: return false
	demo.after_world_step()
	if pop.live.has(1) or demo.creature_views.has(1) or pop.deaths[1].cause!="player_melee": return false
	if pop.restore(true)!=OK or not pop.live.is_empty(): return false
	if pop.restore()!=OK: return false
	print("player respawn, melee kill and death record OK")
	return pop.deaths.size()==4 and pop.live.is_empty()
