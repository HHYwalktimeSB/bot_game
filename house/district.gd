extends "res://house/preview.gd"

const Layout = preload("res://city_layout.gd")
const World = preload("res://world_layout.gd")
const CENTER := Vector3(4,0,-4)
@export var seed_value := 42
@export_range(1,512) var house_count := 64
var city := Layout.new()
var city_id := 0
var plans := []
var parts := []
var cell_size := 64
var grid_offset := Vector2.ZERO
var publication := {}
var transforms := []

func register_box(pos:Vector3,size:Vector3):
	parts.append(AABB(pos-size*.5,size))

func prepare(count:int) -> bool:
	var cfg := ConfigFile.new()
	if cfg.load("res://world.cfg") != OK:
		return false
	cell_size = cfg.get_value("chunks","size_m")
	var generator := WorldGenerator.new()
	var world := World.generate(seed_value,"res://world.cfg",generator)
	if world.is_empty() or not city.setup(world,seed_value,cfg,generator):
		return false
	for i in world.cities.size():
		if world.cities[i].radius > world.cities[city_id].radius:
			city_id = i
	grid_offset = Vector2.ONE * world.side / 2
	plans = city.residential_plans(city_id,count)
	if plans.is_empty():
		return false
	build_template()
	for plan in plans:
		transforms.append(house_transform(plan))
	return true

static func house_transform(plan: Dictionary) -> Transform3D:
	var axes := Basis(Vector3.UP,plan.turns*PI/2).orthonormalized()
	axes = Basis(axes.x.round(),axes.y.round(),axes.z.round())
	return Transform3D(axes,plan.origin-axes*CENTER)

func build_template():
	for i in 3:
		layer = Node3D.new()
		add_child(layer)
		layers.append(layer)
		floor_parts(i)
		if i == 0:
			stairs()
		if i == 2:
			roof()

# Stable keys and millimetre rounding must agree across all resident cells.
static func house_parts(lot: Vector3i, xf: Transform3D, boxes: Array, clip := Rect2()) -> Array:
	var result := []
	var prefix := (1<<61) | (lot.x<<48) | ((lot.y&0xfffff)<<28) | ((lot.z&0xfffff)<<8)
	for j in boxes.size():
		var bounds: AABB = xf*boxes[j]
		var area := Rect2(bounds.position.x,bounds.position.z,bounds.size.x,bounds.size.z)
		if clip.has_area() and not area.intersects(clip): continue
		var bottom := roundi(bounds.position.y*1000)/1000.0
		var top := roundi(bounds.end.y*1000)/1000.0
		result.append({"stable_id":prefix|j,"footprint":area,"size":bounds.size,
			"bottom":bottom,"part_height":top-bottom})
	return result

func publish(count:int) -> bool:
	if not publication.is_empty() or parts.size() > 256:
		return false
	for i in count:
		for part in house_parts(plans[i].id,transforms[i],parts):
			var area: Rect2 = part.footprint
			var first := Vector2i(((area.position+grid_offset)/cell_size).floor())
			var end := Vector2i(((area.end+grid_offset)/cell_size).ceil())
			for x in range(first.x,end.x):
				for z in range(first.y,end.y):
					publication.get_or_add(Vector2i(x,z),[]).append(part)
	for cell in publication:
		if not space.publish_cell(cell,publication[cell]):
			return false
	return space.cache_stats().objects == parts.size()*count

func batch_houses():
	# Batch the prototype by material and floor, reusing one unit box.
	for floor_node in layers:
		var groups := {}
		for m in floor_node.get_children():
			var mesh:Mesh = m.mesh
			var key:Resource = mesh.material if mesh is BoxMesh else mesh
			var xf:Transform3D = m.transform
			if mesh is BoxMesh:
				xf.basis = xf.basis * Basis.from_scale(mesh.size)
			groups.get_or_add(key,[]).append(xf)
			m.free()
		for key in groups:
			var batch := MultiMesh.new()
			batch.transform_format = MultiMesh.TRANSFORM_3D
			if key is Mesh:
				batch.mesh = key
			else:
				var unit := BoxMesh.new()
				unit.material = key
				batch.mesh = unit
			batch.instance_count = transforms.size()*groups[key].size()
			var index := 0
			for house in transforms:
				for xf in groups[key]:
					batch.set_instance_transform(index,house*xf)
					index += 1
			var visual := MultiMeshInstance3D.new()
			visual.multimesh = batch
			if key is Mesh:
				visual.material_override = mats[IVORY]
			floor_node.add_child(visual)

func render_district():
	batch_houses()
	layer = layers[0]
	var district:Dictionary = city.districts[city_id]
	var center:Vector2 = district.center
	block(Vector3(center.x,-.11,center.y),Vector3(3000,.2,3000),"849d77",false)
	for road in district.streets:
		var midpoint:Vector2 = (road.a+road.b)*.5
		var delta:Vector2 = (road.b-road.a).abs()
		block(Vector3(midpoint.x,-.05,midpoint.y),Vector3(maxf(delta.x,6),.1,maxf(delta.y,6)),"667178",false)
	for i in plans.size():
		var length:float = plans[i].origin.distance_to(plans[i].entrance)-7.0
		var size := Vector3(1.75,.1,length)
		block(transforms[i]*Vector3(3,-.05,length*.5),(transforms[i].basis*size).abs(),"c8bfaa",false)

func orbit():
	cam.near = .05 if walking else maxf(.1,distance*.012)
	super()

func set_view(n:int):
	super(n)
	distance = 185
	pitch = .84
	orbit()
	label.text = "%d 栋住宅 · %d 个碰撞体    1 / 2 / 3 分层    拖动旋转 · 滚轮缩放    Tab 步行" % [plans.size(),parts.size()*plans.size()]

func _ready():
	if not prepare(house_count) or not publish(plans.size()):
		push_error("Residential generation failed")
		get_tree().quit(1)
		return
	setup_light()
	cam.far = 2000
	sun_distance()
	render_district()
	max_distance = 900
	orbit_center = plans[0].origin
	entry = transforms[0]*Vector3(3,0,3)
	facing = plans[0].turns*PI/2
	add_child(label)
	label.position = Vector2(18,16)
	label.add_theme_constant_override("outline_size",6)
	set_view(3)
	if "--photos" in OS.get_cmdline_user_args():
		label.hide()
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("res://house/district.png")
		get_tree().quit()

func sun_distance():
	for child in get_children():
		if child is DirectionalLight3D:
			child.directional_shadow_max_distance = 270


