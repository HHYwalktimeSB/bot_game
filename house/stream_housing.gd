extends RefCounted

const District = preload("res://house/district.gd")
const Edits = preload("res://geometry_edits.gd")
var parts := []
var batches := []

func _init():
	var prototype := District.new()
	prototype.add_child(prototype.cam)
	prototype.add_child(prototype.label)
	prototype.build_template()
	parts = prototype.parts
	prototype.transforms.append(Transform3D.IDENTITY)
	prototype.batch_houses()
	for layer in prototype.layers:
		var group := []
		for node in layer.get_children():
			group.append([node.multimesh,node.material_override])
		batches.append(group)
	prototype.free()

# Edits replace the original lot as a whole. Never convert a replacement
# or a special facility into a residence.
func eligible(lot: Dictionary, edits: Edits) -> bool:
	var kind: int = lot.kind_index if lot.has("kind_index") else District.Layout.KINDS.find(lot.kind)
	return kind >= 0 and kind < 4 and minf(lot.size.x,lot.size.z) >= 9. and not edits.changes.has(lot.id)

func prepare(data: Dictionary, edits: Edits) -> void:
	var lots := []
	for lot in data.buildings:
		if eligible(lot,edits):
			lot.house = District.house_transform(lot)
			lot.footprint = Rect2(Vector2(lot.origin.x,lot.origin.z)-Vector2(4.1,4.1),Vector2(8.2,8.2))
			lot.part = lot.footprint.intersection(data.bounds)
			if not lot.part.has_area(): continue
		else:
			lot.stable_id = Edits.stable_id(lot.id)
		lots.append(lot)
	data.buildings = lots
	data.housing = self

func shapes(data: Dictionary) -> Array:
	var result := []
	for lot in data.buildings:
		if not lot.has("house"):
			result.append(lot)
			continue
		result.append_array(District.house_parts(lot.id,lot.house,parts,data.bounds))
	return result

func render(parent: Node3D,xf: Transform3D,upper: Array) -> void:
	for i in batches.size():
		var floor_node := Node3D.new()
		parent.add_child(floor_node)
		floor_node.global_transform = xf
		if i>0: upper[i-1].append(floor_node)
		for pair in batches[i]:
			var node := MultiMeshInstance3D.new()
			node.multimesh = pair[0]
			node.material_override = pair[1]
			floor_node.add_child(node)
