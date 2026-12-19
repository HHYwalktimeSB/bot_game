extends Node3D

var stream := preload("res://chunk_physics.gd").new()
var actors: Array[CharacterBody3D] = []
var home_cell: Vector2i
var monitor := false
var selected := 0
var site_index := 0
var destinations := [0,0]
@export var world_seed := 42
@export var save_slot := "user://streaming_demo"
var lag := false
var message := ""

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

func _ready() -> void:
	add_child(stream)
	stream.geometry_changed.connect(func(cells: Array, _revision: int):
		for cell in cells:
			if stream.floors.has(cell) and stream.floors[cell].has_node("District"):
				stream.floors[cell].get_node("District").queue_free()
	)
	if not stream.configure_world(world_seed, save_slot):
		$HUD.text = "无法初始化世界或存档目录"
		set_physics_process(false)
		return
	for i in 2:
		var actor := CharacterBody3D.new()
		add_child(actor)
		destinations[i] = stream.city_layout.starter
		var spawn: Vector2 = stream.city_layout.districts[destinations[i]].center
		actor.position = Vector3(spawn.x, 2, spawn.y+i*16)
		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3.ONE * 4
		col.shape = shape
		actor.add_child(col)
		box(actor, shape.size, Color.WHITE if i == 0 else Color.ORANGE)
		actors.append(actor)
		stream.track(actor, "player" if i == 0 else "robot")

	home_cell = stream.cell_at(actors[0].position)
	stream.production.install(home_cell)
	var clock := preload("res://tick_scheduler.gd").new()
	clock.tick_completed.connect(stream.production.tick)
	add_child(clock)

func _unhandled_key_input(event: InputEvent) -> void:
	if actors.is_empty() or not event.is_pressed() or event.is_echo():
		return
	if event.keycode == KEY_T:
		stream.production.advance(3600)
	if event.keycode == KEY_Q:
		monitor = not monitor
	if event.keycode == KEY_R:
		if stream.cell_at(actors[selected].position) == home_cell and stream.available(home_cell):
			var result := stream.production.service(home_cell)
			message = "已取件并补矿" if result == OK else error_string(result)
		else:
			message = "请回出生区块操作"
	if event.keycode == KEY_TAB:
		selected = 1-selected
	if event.keycode == KEY_C:
		var districts := stream.city_layout.districts
		destinations[selected] = (destinations[selected]+1) % districts.size()
		var center: Vector2 = districts[destinations[selected]].center
		var actor := actors[selected]
		actor.position = Vector3(center.x,2,center.y+16*selected)
		actor.velocity = Vector3.ZERO
		actor.reset_physics_interpolation()
	if event.keycode == KEY_F:
		var sites: Array = stream.city_layout.districts[0].sites
		if not sites.is_empty():
			var site: Dictionary = sites[site_index % sites.size()]
			site_index += 1
			var actor := actors[selected]
			actor.position = site.structure.entrance + Vector3.UP*2
			actor.velocity = Vector3.ZERO
			actor.reset_physics_interpolation()
			destinations[selected] = 0
			message = site.kind
	if event.keycode == KEY_L:
		lag = not lag
	if event.keycode == KEY_E:
		var cell := stream.cell_at(actors[selected].position)
		if stream.available(cell):
			var state: Dictionary = stream.active[cell].data.state.duplicate(true)
			state.marked = not state.get("marked", false)
			var result := stream.save_state(cell, state)
			message = "已保存" if result == OK else error_string(result)
			if result == OK and stream.floors[cell].has_node("District"):
				stream.floors[cell].get_node("District").queue_free()

func _physics_process(delta: float) -> void:
	stream.delay_ticks = 150 if lag else 0
	var direction := Vector3(float(Input.is_key_pressed(KEY_D))-float(Input.is_key_pressed(KEY_A)),0,
		float(Input.is_key_pressed(KEY_S))-float(Input.is_key_pressed(KEY_W))).normalized()
	var speed := 240.0 if Input.is_key_pressed(KEY_SHIFT) else 30.0
	var waiting := false
	for i in 2:
		var actor := actors[i]
		var desired := direction * speed if i == selected else Vector3.ZERO
		desired.y = actor.velocity.y - 9.8 * delta
		if not stream.advance(actor, desired, delta, 2) and i == selected:
			waiting = true
	var pos := actors[selected].position
	var focus := stream.cell_at(pos)
	var radius := 3 if selected == 0 else 1
	$Camera.size = 185 if selected == 0 else 62
	for cell in stream.floors:
		var tile: StaticBody3D = stream.floors[cell]
		var offset: Vector2i = (cell-focus).abs()
		if maxi(offset.x,offset.y) > radius:
			if tile.has_node("District"):
				tile.get_node("District").queue_free()
			continue
		if stream.available(cell) and not tile.has_node("District"):
			var view := preload("res://city_view.gd").new()
			tile.add_child(view)
			view.build(stream.active[cell].data)
			if cell == home_cell:
				var beacon := Node3D.new()
				view.add_child(beacon)
				var home: Vector2 = stream.city_layout.districts[stream.city_layout.starter].center
				beacon.global_position = Vector3(home.x,0.15,home.y)
				box(beacon,Vector3(5,0.1,5),Color.CYAN)
	var zone := "荒野"
	for district in stream.city_layout.districts:
		var profile: Dictionary = district.profile
		if Vector2(pos.x,pos.z).distance_to(profile.pos) <= profile.radius:
			var title: String = "出生镇" if profile.starter else {"small":"小镇","medium":"中型城市","large":"大型城市"}[profile.tier]
			zone = "%s   危险 %.2f   资源 ×%.2f   敌人密度 ×%.2f" % [title,profile.danger,profile.resources,profile.enemies]
			break
	$Camera.position = pos + Vector3(0,400,145.59)
	$HUD.text = "WASD 移动   Shift 高速   Tab 切换   C 下一城   F 大型设施   L 延迟新请求   E 保存/取消地块标记\n%s   %s   %s   待加载 %d   X %.1f   Z %.1f   %s" % [
		"玩家" if selected == 0 else "机器人", "等待地面" if waiting else "就绪",
		"延迟 150 帧" if lag else "无额外延迟", stream.pending.size(), pos.x, pos.z, message]
	$HUD.text += "\n" + zone


	var now := floori(stream.production.seconds)
	$HUD.text += "\n第 %d 天 %02d:%02d   T 快进一小时   Q 远程查询   R 本地取件并补矿" % [1+now/86400,now/3600%24,now/60%60]
	if monitor or focus == home_cell:
		var s := stream.production.inspect(home_cell)
		$HUD.text += "\n出生镇加工站   电量 %.1f Wh   矿石 %d   零件 %d   已取 %d" % [s.energy/3600.0,s.ore,s.parts,s.get("collected",0)]
