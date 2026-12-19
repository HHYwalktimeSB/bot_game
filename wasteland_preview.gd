extends Node3D

const Layout = preload("res://wasteland_layout.gd")
@export var world_seed := 42
var district := Node3D.new()

func _ready() -> void:
	box(self, Vector3.DOWN * 0.5, Vector3(160, 1, 160), Color("b59b77"), true)
	for i in range(-2, 3):
		box(self, Vector3(i * Layout.STEP, 0, 0), Vector3(Layout.ROAD, 0.04, 160), Color("514c46"))
		box(self, Vector3(0, 0, i * Layout.STEP), Vector3(160, 0.05, Layout.ROAD), Color("514c46"))
	box(self, Vector3.ZERO, Vector3(3, 0.1, 3), Color.AQUAMARINE)
	label(self, "出生点", 1)
	add_child(district)
	rebuild()

func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_pressed() and not event.is_echo() and event.keycode in [KEY_LEFT, KEY_RIGHT]:
		world_seed += 1 if event.keycode == KEY_RIGHT else -1
		rebuild()

func rebuild() -> void:
	for child in district.get_children():
		child.free()
	$Hint.text = "←  种子 %d  →     |     金色为逃生站" % world_seed
	for item in Layout.generate(world_seed):
		build(item)

func build(item: Dictionary) -> void:
	var root := Node3D.new()
	district.add_child(root)
	root.position = item.origin
	root.rotation.y = item.turns * PI / 2
	root.set_meta("plan", item)
	var size: Vector3 = item.size
	var tint: Color = Layout.TYPES[item.kind][1]
	box(root, Vector3.UP * size.y / 2, size, tint.darkened(item.damage * 0.18), true)
	box(root, Vector3(0, 0.02, size.z / 2 + 1), Vector3(3, 0.04, 2), tint)
	label(root, item.kind + ["", " · 轻损", " · 重损"][item.damage], size.y + 1)

func label(parent: Node3D, caption: String, height: float) -> void:
	var tag := Label3D.new()
	tag.text = caption
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.pixel_size = 0.11
	tag.position.y = height
	tag.no_depth_test = true
	parent.add_child(tag)

func box(parent: Node3D, center: Vector3, size: Vector3, tint: Color, solid := false) -> void:
	var view := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = tint
	mesh.material = material
	view.mesh = mesh
	view.position = center
	parent.add_child(view)
	if solid:
		var body := StaticBody3D.new()
		var collision := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		collision.shape = shape
		body.add_child(collision)
		body.position = center
		parent.add_child(body)
