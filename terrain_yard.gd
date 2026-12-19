extends Node3D

const Layout = preload("res://terrain_layout.gd")
const START := Vector3(-2, 0, 0)
var space := TerrainSpace.new()
var avatar := Node3D.new()
var camera := Camera3D.new()
var label := Label.new()
var facing := Vector2.RIGHT

func material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	if color.a < 1:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return mat

func box(parent: Node3D, center: Vector3, size: Vector3, color: Color) -> void:
	var visual := MeshInstance3D.new()
	var shape := BoxMesh.new()
	shape.size = size
	visual.mesh = shape
	visual.material_override = material(color)
	parent.add_child(visual)
	visual.position = center

func ground() -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for z in range(-15,15):
		for x in range(-15,15):
			for offset in [Vector2.ZERO, Vector2.DOWN, Vector2.RIGHT, Vector2.ONE, Vector2.RIGHT, Vector2.DOWN]:
				var p := (Vector2(x,z) + Vector2(offset)) * 4
				var h: float = space.sample(p).height
				surface.set_color(Color("476860") if h < -0.5 else Color("839c75"))
				surface.add_vertex(Vector3(p.x,h,p.y))
	surface.generate_normals()
	var mesh := MeshInstance3D.new()
	mesh.mesh = surface.commit()
	var mat := material(Color.WHITE)
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.material_override = mat
	add_child(mesh)

func _ready() -> void:
	if not Layout.generate(space) or not space.spawn(START):
		push_error("Terrain or spawn failed")
		get_tree().quit(1)
		return
	ground()
	for item in Layout.SOLIDS:
		var rect: Rect2 = item[1]
		var c := rect.get_center()
		box(self, Vector3(c.x,(item[2]+item[3])/2,c.y), Vector3(rect.size.x,item[3]-item[2],rect.size.y),
			Color("ad6745") if item[0] == 12 else Color("4a5465"))
	var river := Layout.RIVER
	box(self, Vector3(river.get_center().x, Layout.WATER_Y-0.01, 0),
		Vector3(river.size.x,0.02,river.size.y), Color("2e99c899"))
	var base := Layout.LADDER_BASE
	var rise := Layout.LADDER_EXIT.y-base.y
	for z in [-0.32,0.32]:
		box(self, base+Vector3(0,rise/2,z), Vector3(0.08,rise,0.08), Color.GOLD)
	for i in range(1,9):
		box(self, base+Vector3(0,rise*i/8,0), Vector3(0.06,0.05,0.7), Color.GOLD)
	add_child(avatar)
	box(avatar, Vector3(0,0.66,0), Vector3(0.45,1.32,0.45), Color("1a3447"))
	box(avatar, Vector3(0,1.535,0), Vector3(0.45,0.43,0.45), Color("ffca4c"))
	add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 12
	camera.current = true
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55,-25,0)
	sun.shadow_enabled = true
	add_child(sun)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("b2ced4")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.55
	camera.environment = env
	add_child(label)
	label.position = Vector2(20,16)
	label.add_theme_constant_override("outline_size", 6)
	publish()

func _unhandled_key_input(event: InputEvent) -> void:
	if not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_SPACE: space.jump()
		KEY_V: space.vault(facing)
		KEY_E:
			if space.state().mode == 3:
				space.detach()
			else:
				space.attach(30)
		KEY_R: space.spawn(START)

func _physics_process(_delta: float) -> void:
	var axes := Input.get_vector("ui_left","ui_right","ui_up","ui_down")
	if axes.length_squared() > 0:
		facing = axes
	space.tick(axes * 3.6, -axes.y)
	publish()

func publish() -> void:
	var state := space.state()
	avatar.position = state.feet
	var target := avatar.position + Vector3(2,0.7,0)
	camera.position = target + Vector3(-5,10,15)
	camera.look_at(target)
	label.text = "M2a    方向键移动    空格跳跃    V 翻墙    E 上梯 / 脱离    ↑ ↓ 攀爬    R 重置\n"
	label.text += "%s    高度 %.2f m    水深 %.2f m    支撑面 %d" % [
		["地面","空中","翻越","梯子"][state.mode],state.feet.y,state.depth,state.support]
