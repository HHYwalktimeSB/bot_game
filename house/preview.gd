extends Node3D
const P = preload("res://house/panels.gd")
const T = preload("res://house/template.gd")
const WOOD = "a36138"
const INK = "273a41"
const IVORY = "f3e5c9"
var layers := []
var layer:Node3D
var cam := Camera3D.new()
var space := TerrainSpace.new()
var shape_count := 0
const WALKER = {"step_height": 0.18}

func register_box(pos:Vector3, size:Vector3):
	var area := Rect2(Vector2(pos.x,pos.z)-Vector2(size.x,size.z)*.5,Vector2(size.x,size.z))
	# Round vertical boundaries once so touching floors and walls agree.
	var lo := roundi((pos.y-size.y*.5)*1000)/1000.0
	var hi := roundi((pos.y+size.y*.5)*1000)/1000.0
	shape_count += 1
	if not space.add_wall(shape_count,area,lo,hi):
		push_error("Rejected house shape %d" % shape_count)
		get_tree().quit(1)
var entry := Vector3(3,0,3)
var facing := 0.0
var orbit_center := Vector3(4,0,-4)
var max_distance := 34.0
var yaw := 0.57
var pitch := 0.48
var distance := 19.0
var walking := false
var view := 3
var label := Label.new()
var mats := {}

func block(pos:Vector3, size:Vector3, color:String, solid:=true, tilt:=0.0):
	var mesh := BoxMesh.new()
	mesh.size = size
	if not mats.has(color):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(color)
		if color.length() == 8:
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mats[color] = mat
	mesh.material = mats[color]
	var m := MeshInstance3D.new()
	m.mesh = mesh
	layer.add_child(m)
	m.position = pos
	m.rotation.z = tilt
	if solid:
		register_box(pos,size)
	return m

func wall_box(w:Dictionary,u:float,y:float,width:float,height:float,depth:float,color:String,solid:=true):
	var f:float = w.fixed * .001
	if w.axis == P.X:
		block(Vector3(u,y,-f),Vector3(width,height,depth),color,solid)
	else:
		block(Vector3(f,y,-u),Vector3(depth,height,width),color,solid)

func floor_parts(index:int):
	var y := 3.2*index
	var holes := [Rect2i(100,3000,3400,4900)] if index == 1 else []
	for r in P.split(Rect2i(-100,-100,8200,8200),holes):
		var c:Vector2i = r.get_center()
		block(Vector3(c.x*.001,y-.1,-c.y*.001),Vector3(r.size.x*.001,.2,r.size.y*.001),"c69b70")
	if index == 2:
		return
	var walls := T.layout(index == 1)
	P.solve(walls)
	for w in walls:
		var thick:float = w.t*.001
		for r in P.split(Rect2i(w.a,0,w.b-w.a,3000),w.cuts):
			var c:Vector2i = r.get_center()
			wall_box(w,c.x*.001,y+c.y*.001,r.size.x*.001,r.size.y*.001,thick,IVORY if w.t==200 else "d4dcd2")
		for h in w.holes:
			var u:float = h.get_center().x*.001
			var width:float = h.size.x*.001
			var door:bool = h.position.y == 0
			var mid := y+(1.1 if door else 1.6)
			for side in [-1,1]:
				wall_box(w,u+side*(width*.5+.037),mid,.086,h.size.y*.001,thick+.08,INK,false)
			wall_box(w,u,y+(2.25 if door else 2.35),width+.16,.106,thick+.08,INK,false)
			if not door:
				wall_box(w,u,mid,width,1.4,.025,"78b9d677")
				wall_box(w,u,mid,.06,1.4,.12,INK,false)
				wall_box(w,u,mid+.27,width,.045,.1,INK,false)
				wall_box(w,u,y+.875,width+.24,.09,thick+.22,WOOD,false)

func stairs():
	block(Vector3(1.75,1.5,-6.75),Vector3(3,.2,1.5),WOOD)
	for i in 10:
		block(Vector3(1,.16*i+.08,-3.15-.3*i),Vector3(1.5,.16,.3),WOOD)
		block(Vector3(2.5,1.68+.16*i,-5.85+.3*i),Vector3(1.5,.16,.3),WOOD)
	block(Vector3(1.75,1.58,-4.5),Vector3(.055,3.16,3),INK)
	for i in 11:
		block(Vector3(3.54,3.68,-3-.48*i),Vector3(.045,.96,.045),INK)
	block(Vector3(3.54,4.16,-5.45),Vector3(.09,.09,4.9),WOOD)
	block(Vector3(.91,3.68,-2.96),Vector3(1.62,.96,.08),INK)

func roof():
	for side in [-1,1]:
		var angle:float = -side*atan(.5)
		block(Vector3(4+side*2.25,7.275,-4),Vector3(4.5*sqrt(1.25),.16,9), "99432c",false,angle)
		for i in 18:
			block(Vector3(4+side*2.25,7.365,.42-i*.52),Vector3(4.5*sqrt(1.25),.05,.045),"c56a45",false,angle)
	block(Vector3(4,8.41,-4),Vector3(.21,.2,9.08),"713224")
	for z in [0,-8]:
		# Attic is sealed by the horizontal top slab.
		var pts := PackedVector3Array()
		for dz in [-.1,.1]:
			pts.append_array([Vector3(0,6.39,z+dz),Vector3(8,6.39,z+dz),Vector3(4,8.39,z+dz)])
		# Build filled gables from the triangular profile.
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for k in [0,1,2,3,5,4,0,2,3,3,2,5,1,4,2,2,4,5,0,3,1,1,3,4]:
			st.add_vertex(pts[k])
		st.generate_normals()
		var m := MeshInstance3D.new()
		m.mesh = st.commit()
		m.material_override = mats[IVORY]
		layer.add_child(m)

func setup_light():
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("c4dfec")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("fff5ea")
	env.ambient_light_energy = .46
	get_viewport().msaa_3d = Viewport.MSAA_4X
	cam.environment = env
	add_child(cam)
	cam.fov = 43
	var sun := DirectionalLight3D.new()
	add_child(sun)
	sun.rotation_degrees = Vector3(-53,32,0)
	sun.shadow_enabled = true
	sun.light_energy = .39

func _ready():
	var heights := PackedFloat64Array()
	heights.resize(17*17)
	heights.fill(-.18)
	for x in [-1,0]:
		for z in [-1,0]:
			if not space.add_tile(Vector2i(x,z),heights):
				push_error("Failed to load yard tile")
				get_tree().quit(1)
				return
	setup_light()
	for i in 3:
		layer = Node3D.new()
		add_child(layer)
		layers.append(layer)
		floor_parts(i)
		if i == 0:
			block(Vector3(4,-.28,-4),Vector3(120,.2,120),"849d77",false)
			for j in 12:
				block(Vector3(3,-.1,.55+j*.91),Vector3(1.75,.2,.87),"c8bfaa")
			stairs()
		if i == 2:
			roof()
	add_child(label)
	label.position = Vector2(18,16)
	label.add_theme_constant_override("outline_size",6)
	label.add_theme_color_override("font_outline_color",Color("17282b"))
	set_view(3)
	if "--photos" in OS.get_cmdline_user_args():
		label.hide()
		for n in [3,2,1]:
			set_view(n)
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("res://house/view%d.png"%n)
		get_tree().quit()

func set_view(n:int):
	view = n
	for i in 3:
		layers[i].visible = i < n

	pitch = .48 if n==3 else 1.19
	distance = 19 if n==3 else 16
	label.text = "1  一楼    2  二楼    3  全屋     拖动旋转 · 滚轮缩放     Tab  进入住宅"
	orbit()

func orbit():
	var target:Vector3 = orbit_center + Vector3.UP * [0,1,4,3.6][view]
	cam.position = target+Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))*distance
	cam.look_at(target)

func _input(e):
	if e is InputEventKey and e.pressed and not e.echo:
		if e.keycode == KEY_TAB or (walking and e.keycode == KEY_ESCAPE):
			walking = not walking
			yaw = facing
			set_view(3)
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if walking else Input.MOUSE_MODE_VISIBLE
			cam.fov = 75 if walking else 43
			if walking:
				label.text = "WASD  移动    鼠标  环顾    Esc  返回全景"
				if not space.spawn(entry,WALKER):
					push_error("House spawn blocked")
					walking = false
					Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
					return
				pitch = 0
		elif not walking and e.keycode in [KEY_1,KEY_2,KEY_3]:
			set_view(e.keycode-KEY_0)
	if e is InputEventMouseMotion and (walking or e.button_mask & MOUSE_BUTTON_MASK_LEFT):
		yaw -= e.relative.x*.005
		pitch = clampf(pitch+e.relative.y*.005,-1.48 if walking else .05,1.48)
		if not walking:
			orbit()
	if not walking and e is InputEventMouseButton and e.pressed:
		distance = clampf(distance+int(e.button_index==5)-int(e.button_index==4),6,max_distance)
		orbit()

func _physics_process(_dt):
	if not walking:
		return
	var d := Vector3(int(Input.is_key_pressed(KEY_D))-int(Input.is_key_pressed(KEY_A)),0,int(Input.is_key_pressed(KEY_S))-int(Input.is_key_pressed(KEY_W))).normalized().rotated(Vector3.UP,yaw)
	if not space.tick(Vector2(d.x,d.z)*3):
		return
	var state := space.state()
	cam.position = state.feet+Vector3.UP*1.62
	cam.rotation = Vector3(-pitch,yaw,0)
	label.text = "TerrainSpace  ·  WASD 移动    Esc 返回    脚高 %.2f m    支撑 %d" % [state.feet.y,state.support]


