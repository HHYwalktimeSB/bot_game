extends Node3D

@export var automated := false
@export var residential := true
const Population = preload("res://house/population.gd")
@export_range(1,10000,1,"or_greater") var creature_count := 256
@export_range(1,256) var creature_active_limit := 32
var wildlife: Population
var creature_views := {}
var sound_marker: Node3D
var wildlife_info: Label
@export var world_seed := 42
@export var count := 2
@export var ticks := 240
@export var functional := true
@export var host := false
@export_file("*.wasm") var program := "res://bin/drive.wasm"
const WALL := 9000000
@export var save_slot := "user://m35_demo"
@onready var stream := preload("res://chunk_physics.gd").new()
@onready var geo := preload("res://city_geometry.gd").new(stream)
var home: Vector2
var step := 0
var accumulated := 0.0
var terminal := false
var paused := false
var single := false
var edges := {}
var mine := false
var mixed := false
var legacy_constraints := false
var obstacles := false
var legacy_grid := false
var legacy_events := false
var contact_log := ""
var slow_log := ""
var mine_center := Vector2.ZERO
var lane_spacing := 1.62
var global_solver := false
@export var sequential_solver := false
@export var legacy_ccd := false
@export var ccd315 := false
var straight := false
var breakdown := false
var window_ticks := 0
var warming := true
var warm_batches := 0
var warm_us := 0
var warm_max_us := 0
@export_range(0,64) var vm_workers := 0
@export var vm_jit := true
@export var legacy_vm := false
var profiles: Array[Dictionary] = []
var samples: Array[int] = []
var previous := {}
var current := {}
var views := {}
var cells := {}
var headless := DisplayServer.get_name()=="headless"
var done := false
var visuals := not headless or OS.get_cmdline_user_args().has("--views")

# Compare stages on the same slow ticks. Individual percentiles are not additive.
func summarize(rows: Array[Dictionary]) -> Dictionary:
	rows.sort_custom(func(a,b): return a.total>b.total)
	var tail := ceili(rows.size()*.05)
	var result := {}
	for key in rows[0]:
		var total := 0.0
		var slow := 0.0
		var values := []
		for i in rows.size():
			var value := float(rows[i][key])
			total += value
			if i<tail: slow += value
			values.append(value)
		values.sort()
		result[key] = [snappedf(total/rows.size(),.01),
			snappedf(values[ceili(values.size()*.95)-1],.01),snappedf(slow/tail,.01)]
	return result

func finish(reason := "") -> void:
	done = true
	set_process(false)
	var report := {"ok":reason.is_empty(),"reason":reason,"tick":step,"robots":count,
		"seed":world_seed,"program":program,"mine":mine,"lane_spacing":lane_spacing,"global_solver":global_solver,"sequential_solver":sequential_solver,"straight":straight,"checks":functional,"host":host}
	if not samples.is_empty():
		report.legacy_ccd=legacy_ccd
		report.ccd315=ccd315
		report.grid316=legacy_grid
		report.ccd317=legacy_events
		report.ccd318=legacy_constraints
		report.mixed=mixed
		report.obstacles=obstacles
		report.legacy_vm=legacy_vm
		report.warmup = {"batches":warm_batches,"us":warm_us,"max_us":warm_max_us}
		samples.sort()
		report.over_60hz = samples.size()-samples.bsearch(16667)
		report.merge({"p99_us":samples[ceili(samples.size()*.99)-1],"p95_us":samples[ceili(samples.size()*.95)-1],"max_us":samples.back(),
			"samples":samples.size(),"median_us":samples[samples.size()/2]})
	if not profiles.is_empty():
		for path in [contact_log,slow_log]:
			if path=="": continue
			var out := FileAccess.open(path, FileAccess.WRITE)
			if out:
				for i in profiles.size():
					var row:=profiles[i]
					if path==contact_log or row.over_budget:
						row["slow_tick"]=i+1
						out.store_line(JSON.stringify(row))
						row.erase("slow_tick")
				out.close()
			else:
				report.ok=false
				report.reason="profile log open failed"
				reason=report.reason
		var budgets := {"capped":0,"stopped":0,"stopped_distance":0.0,"discarded":0.0}
		for row in profiles:
			for key in budgets: budgets[key]+=row[key]
		report.budgets=budgets
		report.profile = summarize(profiles)
	if step>0:
		report.vm = geo.world.vm_stats()
		report.feet = str(geo.world.state().feet)
		var moving := 0
		for row in geo.world.snapshots():
			if absf(row.left)+absf(row.right)>.001: moving += 1
		report.motor_active = moving
	print(JSON.stringify(report))
	$HUD.text = JSON.stringify(report)
	if automated or headless:
		get_tree().quit(int(not reason.is_empty()))

func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	if automated:
		for arg in OS.get_cmdline_user_args():
			if arg=="--mine": mine = true
			if arg=="--mixed": mixed = true
			if arg=="--obstacles": obstacles = true
			if arg=="--grid316": legacy_grid = true
			if arg=="--ccd317": legacy_events = true
			if arg=="--ccd318": legacy_constraints = true
			if arg.begins_with("--contact-log="): contact_log = arg.trim_prefix("--contact-log=")
			if arg.begins_with("--slow-log="): slow_log = arg.trim_prefix("--slow-log=")
			if arg=="--mine-wide":
				mine = true
				lane_spacing = 1.82
			if arg=="--mine-lanes":
				mine = true
				lane_spacing = 1.70
			if arg=="--global": global_solver = true
			if arg=="--sequential": sequential_solver = true
			if arg=="--legacy-ccd": legacy_ccd = true
			if arg=="--ccd315": ccd315 = true
			if arg=="--vm-interpreter": vm_jit = false
			if arg=="--legacy-vm": legacy_vm = true
			if arg.begins_with("--vm-workers="):
				var value := arg.get_slice("=",1)
				vm_workers = value.to_int() if value.is_valid_int() else -1
			if arg=="--straight": straight = true
			if arg=="--profile":
				breakdown = true
				host = true
			if arg=="--host": host = true
			if arg=="--no-warmup": warming = false
			if arg=="--no-checks": functional = false
			if arg.begins_with("--count="): count = arg.get_slice("=",1).to_int()
			if arg.begins_with("--ticks="): ticks = arg.get_slice("=",1).to_int()
			if arg.begins_with("--window="): window_ticks = arg.get_slice("=",1).to_int()
			if arg.begins_with("--seed="): world_seed = arg.get_slice("=",1).to_int()
			if arg.begins_with("--program="): program = arg.trim_prefix("--program=")
	else:
		functional = false
		host = false
	if ((mixed or obstacles) and not mine) or ((slow_log!="" or contact_log!="") and not breakdown) or count<1 or ticks<1 or (functional and ticks<120) or window_ticks<0 or (window_ticks>0 and not breakdown):
		finish("invalid configuration")
		return
	add_child(stream)
	stream.set_physics_process(false)
	if automated:
		save_slot = "user://m35_test/%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
	if not stream.configure_world(world_seed,save_slot):
		finish("world setup")
		return
	home = stream.city_layout.districts[stream.city_layout.starter].center
	if residential and not automated:
		stream.housing = stream.Housing.new()
		stream.geometry_changed.connect(refresh_views)
	if not geo.spawn_player(Vector3(home.x,0,home.y)):
		finish("spawn")
		return
	stream.production.install(stream.cell_at(Vector3(home.x,0,home.y)))
	if automated and not geo.world.add_wall(WALL,Rect2(home+Vector2(6,-2),Vector2(.3,4)),0,3):
		finish("wall")
		return
	var bytes := FileAccess.get_file_as_bytes(program)
	if not geo.world.configure_vm(vm_workers,vm_jit,not legacy_vm):
		finish("invalid VM settings")
		return
	var columns := 64 if count>=2048 else (32 if count==1024 else 16)
	var rows := (count >> 6) if count>=2048 else (16 if count==256 else 32)
	var half_pad := Vector2((columns-1)*lane_spacing,(rows-1)*1.62)*.5
	if mine:
		if count not in [256,512,1024,2048,3072,4096,6144,8192]:
			finish("mine requires --count=256, 512, 1024, 2048, 3072, 4096, 6144 or 8192")
			return
		var found := false
		for j in 128:
			mine_center = home+Vector2(40+(j%8)*48,40+floori(j/8.0)*48)
			var area := geo.cast(mine_center,Vector2.ZERO,maxf(20.,half_pad.length()+.8))
			if area.ready and not area.has("id"):
				found = true
				break
		if not found:
			finish("no clear mine pad")
			return
		print("Mine center ",mine_center)
	var spread_columns := 64 if count>4096 else 20
	var slot := 0
	for i in count:
		var p: Vector2
		while true:
			p = home+Vector2((slot%spread_columns)*2.5-4,5+floori(float(slot)/spread_columns)*4)
			slot += 1
			if mine:
				p = mine_center+Vector2((i%columns-(columns-1)*.5)*lane_spacing,
					(floori(float(i)/columns)-(rows-1)*.5)*1.62)
			var hit := geo.cast(p,Vector2.ZERO,.8 if mine else (1.85 if i==1 else .85))
			if mine and hit.has("id"):
				finish("mine spawn overlap")
				return
			if not hit.ready:
				finish("robot placement")
				return
			if not hit.has("id"): break
		var err := geo.world.add_program(i+1,bytes,p,false)
		if not err.is_empty() or not geo.world.configure_robot(i+1,i==1 and not mine):
			finish("robot setup "+err)
			return
		if mine:
			var rpm := -1000 if i*2<count else 1000
			if mixed:
				var lane := i%8
				rpm = (1 if rpm>0 else -1)*(1000-65*lane)
				geo.world.radio(i+1,rpm,rpm if lane%3 else rpm*4/5)
			else:
				geo.world.radio(i+1,rpm,rpm)
		elif automated: geo.world.radio(i+1,1000,1000 if straight or i%3 else 600)
	if obstacles:
		for row in range(1,rows,4):
			for col in columns:
				var pos := mine_center-half_pad+Vector2(col*lane_spacing,(row-.5)*1.62)
				if not geo.world.add_wall(WALL+1+row*columns+col,Rect2(pos-Vector2(.6,.005),Vector2(1.2,.01)),0,3):
					finish("obstacle placement")
					return
	if stream.housing and not start_wildlife():
		finish("creature spawn")
		return
	if visuals:
		$Camera.size = maxf(36.,maxf(half_pad.x,half_pad.y)*2+4) if mine else 28
		if automated:
			var wall := Node3D.new()
			add_child(wall)
			wall.position = Vector3(home.x+6.15,1.5,home.y)
			box(wall,Vector3(.3,3,4),Color.TOMATO)
		capture()
		previous = current
		display_frame(1)

func refresh_views(changed: Array,_version: int) -> void:
	for cell in changed:
		if cells.has(cell):
			cells[cell].queue_free()
			cells.erase(cell)

func start_wildlife() -> bool:
	wildlife = Population.new()
	if not wildlife.start(geo,home,creature_count,creature_active_limit): return false
	geo.population = wildlife
	if visuals:
		sound_marker = Node3D.new()
		add_child(sound_marker)
		box(sound_marker,Vector3(.32,.32,.32),Color.CYAN)
		wildlife_info = Label.new()
		add_child(wildlife_info)
		wildlife_info.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
		wildlife_info.offset_left = 12
		wildlife_info.offset_top = -66
		show_wildlife()
	return true

func show_wildlife() -> void:
	var player: Vector3 = geo.world.state().feet
	for id in creature_views.keys():
		if not wildlife.live.has(id) or wildlife.live[id].offline or wildlife.live[id].feet().distance_to(player)>=60.:
			creature_views[id].hide()
			creature_views[id].queue_free()
			creature_views.erase(id)
	for id in wildlife.spatial.active:
		var p: Vector3 = wildlife.live[id].feet()
		if wildlife.live[id].offline or p.distance_to(player)>=60.: continue
		if not creature_views.has(id):
			var node := Node3D.new()
			add_child(node)
			box(node,Vector3(.55,.8,.55),Color.ORANGE_RED)
			creature_views[id] = node
		var actor = wildlife.live[id]
		var view: Node3D = creature_views[id]
		view.position = p+Vector3.UP*.4
		var mat: StandardMaterial3D = view.get_child(0).mesh.material
		mat.albedo_color = Color.WHITE if actor.hit_until>wildlife.sim_tick else (Color.YELLOW if actor.strike_at else Color.ORANGE_RED)
		view.scale.y = 1.2 if actor.strike_at else 1.
	sound_marker.visible = wildlife.destination.is_finite() and wildlife.destination.distance_to(player)<60.
	if sound_marker.visible: sound_marker.position = wildlife.destination+Vector3.UP*.4
	var counts := wildlife.census()
	var nearest := wildlife.nearest(player,INF,true)
	var status := "No survivors" if wildlife.live.is_empty() else "No local creatures"
	if nearest:
		var a = wildlife.live[nearest]
		status = "#%d %s %.1f m  HP %d" % [nearest,"BITE" if a.strike_at else a.Mode.keys()[a.mode],a.feet().distance_to(player),a.hp]
	if wildlife.sim_tick < wildlife.notice_until: status = wildlife.notice
	var source := "upstairs" if wildlife.destination.is_finite() else ("robot" if wildlife.beacon else "off")
	if wildlife.player_hp<=0: status = "Defeated - R to respawn"
	wildlife_info.modulate = Color.SALMON if wildlife.player_hp<=0 or wildlife.sim_tick<wildlife.hurt_until else Color.WHITE
	wildlife_info.text = "HP %d/%d   F melee   Q push   %s   Local %d/%d   L0 idle %d / moving %d   Dead %d/%d\nB robot   G shout   N upstairs   X quiet   Beacon %s   K save / L load   H house   M district" % [
		wildlife.player_hp,Population.PLAYER_HP,status,counts.active,wildlife.active_limit,counts.idle,counts.travelling,counts.dead,counts.initial,source]

func _unhandled_key_input(event: InputEvent) -> void:
	if done or not event.is_pressed() or event.is_echo(): return
	if automated:
		if event.keycode==KEY_P: paused = not paused
		if event.keycode==KEY_N: single = true
		return
	if wildlife and wildlife.player_hp<=0:
		if event.keycode==KEY_R and geo.spawn_player(Vector3(home.x,0,home.y)):
			wildlife.player_hp = Population.PLAYER_HP
			wildlife.hurt_until = wildlife.sim_tick+120
			edges.clear()
			if visuals:
				capture()
				previous = current
		return
	if event.keycode==KEY_T: terminal = not terminal
	if event.keycode==KEY_SPACE: edges.jump = true
	if event.keycode==KEY_E: edges.vault = true
	if wildlife:
		match event.keycode:
			KEY_F: wildlife.swing_requested = true
			KEY_K: wildlife.manual_slot(true)
			KEY_L: wildlife.manual_slot(false)
			KEY_DELETE:
				if event.shift_pressed:
					var id := wildlife.nearest(geo.world.state().feet,7.,true)
					var error := wildlife.kill(id,"test") if id else ERR_DOES_NOT_EXIST
					wildlife.notice = "Confirming #%d" % id if error==OK else error_string(error)
					wildlife.notice_until = wildlife.sim_tick+180
			KEY_B:
				wildlife.beacon = not wildlife.beacon
				wildlife.destination = Vector3.INF
			KEY_G:
				wildlife.destination = Vector3.INF
				wildlife.pulse = true
			KEY_N: wildlife.choose_house()
			KEY_X:
				wildlife.destination = Vector3.INF
				wildlife.beacon = false
			KEY_H, KEY_M:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
				get_tree().change_scene_to_file("res://house/creature.tscn" if event.keycode == KEY_H else "res://house/creature_district.tscn")

func axis(a: Key,b: Key) -> float:
	return float(Input.is_key_pressed(a))-float(Input.is_key_pressed(b))

func controls() -> Dictionary:
	if automated:
		var input := {"move":Vector2.RIGHT if step<120 else Vector2.LEFT}
		if sequential_solver: input._sequential = true
		if legacy_ccd: input._legacy_ccd = true
		if ccd315: input._ccd315 = true
		if legacy_grid: input._grid316 = true
		if legacy_events: input._ccd317 = true
		if legacy_constraints: input._ccd318 = true
		if contact_log!="": input._audit_contacts=true
		return input
	var drive := axis(KEY_UP,KEY_DOWN)
	var turn := axis(KEY_RIGHT,KEY_LEFT)
	geo.world.radio(2 if count>1 else 1,int((drive+turn)*1000),int((drive-turn)*1000))
	var cmd := {"move":Vector2(axis(KEY_D,KEY_A),axis(KEY_S,KEY_W)),
		"shove":Input.is_key_pressed(KEY_Q),"terminal":terminal,"sprint":Input.is_key_pressed(KEY_SHIFT),
		"crouch":Input.is_key_pressed(KEY_CTRL)}
	cmd.merge(edges)
	if sequential_solver: cmd._sequential = true
	if legacy_ccd: cmd._legacy_ccd = true
	if ccd315: cmd._ccd315 = true
	if legacy_grid: cmd._grid316 = true
	if legacy_events: cmd._ccd317 = true
	if legacy_constraints: cmd._ccd318 = true
	return cmd

func verify() -> void:
	var state := geo.world.state()
	var f: Vector3 = state.feet
	var p := Vector2(f.x,f.z)-home
	if step==60 and p.distance_to(Vector2(3.7,0))>=.06:
		finish("checkpoint expected (3.7,0) +/-0.06 actual "+str(p))
		return
	if step<=120 and p.x>5.681:
		finish("penetration "+str(p))
		return
	if step>=100 and step<=120:
		var contact := geo.world.cast(home+p,Vector2(.002,0),.32,0,0,1.75)
		if contact.get("id",0)!=WALL or absf(p.x-5.68)>.002:
			finish("expected wall x=5.68 actual "+str(p)+" hit "+str(contact))
			return
	for row in geo.world.snapshots():
		if row.tick!=step or not row.error.is_empty() or state.tick!=step:
			finish("VM or clock mismatch "+str(row))
			return

func _process(delta: float) -> void:
	if done or (wildlife and wildlife.player_hp<=0): return
	if warming:
		var start := Time.get_ticks_usec()
		var result := geo.warm_spawn()
		var elapsed := Time.get_ticks_usec()-start
		warm_batches+=1
		warm_us+=elapsed
		warm_max_us=maxi(warm_max_us,elapsed)
		if result=="Pending":
			return
		if result not in ["Ready","Deferred"]:
			finish("spawn geometry "+result)
			return
		warming=false
	if not paused: accumulated += delta*60*(.1 if terminal else 1.)
	var fast := headless and automated
	var budget := 32 if fast else mini(8,floori(accumulated))
	if paused: budget = int(single)
	single = false
	for i in budget:
		var cmd := controls()
		if global_solver: cmd._global = true
		if breakdown: cmd._profile = true
		var begin := Time.get_ticks_usec() if host else 0
		if not geo.advance_world(cmd):
			finish("world step "+geo.status)
			return
		if host: samples.append(Time.get_ticks_usec()-begin)
		if breakdown:
			var row := geo.world.step_profile()
			row.merge(geo.timings)
			row.total = samples.back()
			row.solver = row.grouping+row.grid+row.search+row.response+row.propagation
			row.vm_other = row.vm-row.vm_batch
			row.over_budget = int(row.total>1000000.0/60)
			profiles.append(row)
		edges.clear()
		step += 1
		after_world_step()
		if window_ticks>0 and (step%window_ticks==0 or step==ticks):
			var first := step-1-(step-1)%window_ticks
			var active := 0
			var fleet := geo.world.snapshots()
			for robot in fleet:
				if robot.tick!=step or robot.error!="":
					finish("VM or clock mismatch "+str(robot))
					return
				if absf(robot.left)+absf(robot.right)>.001: active += 1
			if fleet.size()!=count or geo.world.state().tick!=step:
				finish("fleet or clock mismatch")
				return
			print(JSON.stringify({"start":first+1,"end":step,"active":active,
				"profile":summarize(profiles.slice(first,step))}))
		if not fast and not paused: accumulated -= 1
		if functional: verify()
		if done: return
		if visuals: capture()
		if wildlife and wildlife.player_hp<=0:
			accumulated = 0.
			break
		if automated and step==ticks:
			finish()
			return
	if visuals: display_frame(1 if paused or fast else minf(1,accumulated))

func after_world_step() -> void:
	if wildlife and not geo.wildlife_stepped and not wildlife.simulate(geo.world): finish("creature geometry")
	geo.wildlife_stepped = false
	if wildlife and visuals: show_wildlife()

func capture() -> void:
	previous = current
	var state := geo.world.state()
	current = {0:[state.feet,0.,state.height]}
	for row in geo.world.snapshots():
		current[row.id] = [Vector3(row.x,row.y,row.z),row.yaw,.65 if row.id==2 and not mine else .45]

func display_frame(alpha: float) -> void:
	var focus: Vector3 = previous[0][0].lerp(current[0][0],alpha)
	if mine: focus = Vector3(mine_center.x,0,mine_center.y)
	$Camera.position = focus+Vector3(0,80,29.118)
	var center := stream.cell_at(focus)
	for cell in cells.keys():
		if (cell-center).length_squared()>2:
			cells[cell].queue_free()
			cells.erase(cell)
	for x in range(-1,2):
		for z in range(-1,2):
			var key := center+Vector2i(x,z)
			if cells.has(key): continue
			var data := stream.generate_cell(key)
			if data.is_empty(): continue
			var district := preload("res://city_view.gd").new()
			add_child(district)
			district.build(data)
			cells[key] = district
	if wildlife:
		var level := (2 if focus.y > 1.65 else 1) if $Camera.projection == Camera3D.PROJECTION_ORTHOGONAL else 3
		for district in cells.values(): district.show_floors(level)
	for id in current:
		var row: Array = current[id]
		if row[0].distance_squared_to(focus)>2500:
			if views.has(id):
				views[id].queue_free()
				views.erase(id)
			continue
		if not views.has(id):
			var node := Node3D.new()
			add_child(node)
			box(node,Vector3(.64,1,.64) if id==0 else Vector3(1.6,1,3.6 if id==2 and not mine else 1.6),
				Color.WHITE if id==0 else Color.ORANGE)
			views[id] = node
		var view: Node3D = views[id]
		view.scale.y = row[2]
		view.position = previous[id][0].lerp(row[0],alpha)+Vector3.UP*row[2]*.5
		view.rotation.y = lerp_angle(previous[id][1],row[1],alpha)
	$HUD.text = "Tick %d   stamina %.1f   %s" % [step,geo.world.state().stamina,
		"P pause / N step" if automated else "WASD  Shift  Ctrl  Space  E vault  Arrows robot  T slow x0.1"]


func box(parent: Node3D, size: Vector3, color: Color) -> void:
	var view := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mesh.material = mat
	view.mesh = mesh
	parent.add_child(view)
