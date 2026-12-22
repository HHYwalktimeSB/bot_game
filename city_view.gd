extends Node3D

const Layout = preload("res://wasteland_layout.gd")
var upper := [[],[]]
var cut := -1

func show_floors(level: int) -> void:
	if level == cut: return
	cut = level
	for i in upper.size():
		for layer in upper[i]: layer.visible = level > i+1

func block(rect: Rect2, bottom: float, height: float, tint: Color) -> void:
	if not rect.has_area():
		return
	var center := rect.get_center()
	var view := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(rect.size.x,height,rect.size.y)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mesh.material = mat
	view.mesh = mesh
	add_child(view)
	view.global_position = Vector3(center.x,bottom+height/2,center.y)

func asphalt(polygons: Array, height: float, tint: Color) -> void:
	if polygons.is_empty():
		return
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	for polygon in polygons:
		for index in Geometry2D.triangulate_polygon(polygon):
			var p: Vector2 = polygon[index]
			surface.add_vertex(to_local(Vector3(p.x,height,p.y)))
			count += 1
	if count == 0:
		return
	var view := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = tint
	view.material_override = mat
	view.mesh = surface.commit()
	add_child(view)

func build(data: Dictionary) -> void:
	name = "District"
	var tint := Color("b69870") if data.cities.is_empty() else Color("a9977d")
	if data.state.get("marked",false):
		tint = Color("deae44")
	block(data.bounds,-1,1,tint)
	asphalt(data.streets,0.04,Color("565456"))
	asphalt(data.highways,0.08,Color("383f46"))
	for site in data.sites:
		block(site.pad.intersection(data.bounds),0,0.02,Color("91877b") if site.kind == "机场" else Color("865f45"))
		block(site.strip.intersection(data.bounds),0.02,0.02,Color("46494c") if site.kind == "机场" else Color("57392c"))
		if site.kind == "机场":
			var line: Rect2 = site.strip.grow_individual(-2,-site.strip.size.y/2+0.4,-2,-site.strip.size.y/2+0.4)
			block(line.intersection(data.bounds),0.04,0.01,Color.WHITE)
	for plan in data.buildings:
		if plan.has("house"):
			if data.bounds.has_point(plan.footprint.get_center()):
				data.housing.render(self,plan.house,upper)
			continue
		var color: Color = Color("b0c1cd") if plan.kind == "机场" else Layout.TYPES[plan.kind][1]
		var h: float = plan.size.y
		block(plan.part,0,h,color.darkened(0.12*plan.damage))
		# Inset the roof in global lot space before clipping at chunk edges.
		var roof: Rect2 = plan.footprint.grow(-0.65)
		block(roof.intersection(data.bounds),h,0.12,color.lightened(0.18).darkened(0.2*plan.damage))
