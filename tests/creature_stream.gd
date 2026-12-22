extends SceneTree
const Scene = preload("res://exploration.tscn")
const TRIP := [
	Vector3(3,0,2),Vector3(3,0,-2.5),Vector3(1,0,-2.5),
	Vector3(1,1.6,-6.8),Vector3(2.5,1.6,-6.8),Vector3(2.5,3.2,-2.5),
	Vector3(4.1,3.2,-2.5),Vector3(4.1,3.2,-6),Vector3(6,3.2,-6)]
var demo = Scene.instantiate()
var forced_reload := false

func _initialize():
	call_deferred("run")

func run():
	demo.visuals = true
	demo.creature_count = 4
	demo.save_slot = "user://m5_stream/%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
	root.add_child(demo)
	demo.set_process(false)
	for attempt in 100:
		if not demo.warming: break
		demo._process(0.)
	var ok: bool = not demo.done and not demo.warming and exercise()
	print("M5 stream ",ok)
	demo.free()
	quit(0 if ok else 1)

func exercise() -> bool:
	var a = demo.wildlife.live[1]
	var stream = demo.stream
	var start_cell: Vector2i = stream.cell_at(a.feet())
	demo.wildlife.choose_house()
	var first: Vector3 = demo.wildlife.destination
	if not first.is_finite(): return false
	var xf: Transform3D
	var remote := Vector3.INF
	for lot in stream.city_layout.generator.buildings(Rect2(a.position,Vector2.ZERO).grow(115.)):
		if lot.kind_index >= 4 or minf(lot.size.x,lot.size.z)<9.: continue
		var house: Transform3D = stream.housing.District.house_transform(lot)
		var room: Vector3 = house*TRIP[-1]
		if room.is_equal_approx(first): xf = house
		var span: Vector2i = stream.cell_at(room)-start_cell
		if absi(span.x)>=2 and room.distance_to(first)<115.: remote = room
	if not remote.is_finite() or xf*TRIP[-1] != first: return false
	if stream.cell_at(xf*TRIP[0]) == start_cell: return false
	if not demo.geo.spawn_player(Vector3(demo.home.x+256,0,demo.home.y)): return false
	demo.capture()
	demo.display_frame(1.)
	if demo.cells.has(start_cell): return false
	for dest in [first,remote,first]:
		demo.wildlife.destination = dest
		var landing := false
		for i in 7000:
			var old: Vector3 = a.feet()
			demo._process(1./60.)
			if demo.done or a != demo.wildlife.live[1] or a.source != a.DISTRICT_BEACON: return false
			var p: Vector3 = a.feet()
			if absf(old.y-p.y)>.181 or Vector2(old.x-p.x,old.z-p.z).length()>.041: return false
			if absf(p.y-1.6)<.01: landing = true
			if p.distance_to(dest)<1.11: break
		print("sound ",dest," feet ",a.feet()," cells ",a.resident.size()," releases ",a.evictions)
		if not landing or a.feet().distance_to(dest)>1.11: return false
		if not a.offline or not a.resident.is_empty(): return false
	if a.evictions == 0: return false
	demo.wildlife.destination = Vector3.INF
	# Start beside the group that has gathered at the sound source.
	if not demo.geo.spawn_player(xf*Vector3(4.1,3.2,-5.)): return false
	demo.capture()
	demo.display_frame(1.)
	if not demo.cells.has(start_cell) or demo.cells[start_cell].upper[0].is_empty(): return false
	# Isolate the long streaming replay from defeat. Bites still move the player.
	demo.wildlife.hurt_until = demo.wildlife.sim_tick+10000
	for direction in [-1,1]:
		if direction>0:
			# Lead pursuers away from the door before turning back.
			if not walk(xf*Vector3(3,0,6)): return false
			if not walk(xf*Vector3(5,0,6)): return false
			if not walk(xf*Vector3(5,0,2)): return false
			if not walk(xf*TRIP[0]): return false
		for i in range(1 if direction>0 else 2,TRIP.size()):
			var goal: Vector3 = xf*TRIP[i if direction>0 else TRIP.size()-1-i]
			if not walk(goal,direction>0 and i>=TRIP.size()-2,direction<0 and i>=6):
				print("failed walk ",i,goal)
				return false
		# The crowd now follows the player all the way outside. Call it back
		# through the stairwell once the floor cuts off line of sight.
		demo.wildlife.destination = demo.geo.world.state().feet
		for i in (650 if direction<0 else 850):
			if not demo.geo.advance_world({}):
				print("wait rejected ",i)
				return false
			demo.after_world_step()
			if not separated():
				print("crowd ",i)
				return false
		demo.wildlife.destination = Vector3.INF
		var player: Vector3 = demo.geo.world.state().feet
		# The leading animal can change when passing through the door.
		var leader = demo.wildlife.live[demo.wildlife.nearest(player)]
		print("pursuit ",player," leader ",leader.creature_id," feet ",leader.feet())
		if leader.mode != leader.Mode.CHASE or leader.feet().distance_to(player)>.95: return false
	return forced_reload

func separated() -> bool:
	var player: Vector3 = demo.geo.world.state().feet
	for a in demo.wildlife.live.values():
		if a.offline: return false
		if player.y<a.elevation+.799 and player.y+1.749>a.elevation and a.position.distance_to(Vector2(player.x,player.z))<.720:
			print("collision ",player," animal ",a.feet()," distance ",player.distance_to(a.feet()))
			return false
		for b in demo.wildlife.live.values():
			if a.creature_id>=b.creature_id or absf(a.elevation-b.elevation)>=a.HEIGHT: continue
			if a.position.distance_to(b.position)<a.SPACING: return false
	return true

func walk(goal: Vector3, clear_path := false, sprint := false) -> bool:
	for i in 260:
		var a = demo.wildlife.live.values()[0]
		for candidate in demo.wildlife.live.values():
			if candidate.mode==candidate.Mode.CHASE and absf(candidate.elevation-1.6)<.01:
				a = candidate
				break
		var cell: Vector2i = demo.stream.cell_at(a.feet())
		var reload_now: bool = not forced_reload and a.mode == a.Mode.CHASE and absf(a.elevation-1.6)<.01
		var before: Vector3 = a.feet()
		if reload_now:
			a.drop(cell)
			if a.resident.has(cell) or not demo.geo.world.release_cell(cell,true): return false
		var p: Vector3 = demo.geo.world.state().feet
		var d := Vector2(goal.x-p.x,goal.z-p.z)
		var cmd := {"shove":true,"sprint":sprint and d.length()>1.,"move":(d*4.).limit_length(.6)}
		# A pair pinned in the doorway cannot be pushed as a chain.
		if clear_path and i>=120 and i%30==0: demo.wildlife.swing_requested = true
		if not demo.geo.advance_world(cmd):
			print("rejected ",p," ",goal)
			return false
		demo.after_world_step()
		if not separated():
			print("overlap ",p)
			return false
		if reload_now:
			if not a.resident.has(cell) or not demo.geo.loaded.has(cell): return false
			if demo.wildlife.live[a.creature_id] != a or a.mode != a.Mode.CHASE or a.feet().distance_to(before)>.19: return false
			forced_reload = true
		if d.length()<.01 and absf(p.y-goal.y)<.03: return true
	for b in demo.wildlife.live.values(): print(b.feet())
	print("stuck ",demo.wildlife.player_hp," ",demo.geo.world.state().feet," goal ",goal)
	return false
