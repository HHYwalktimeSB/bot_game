extends SceneTree

const District = preload("res://house/district.gd")

func check(district, base: float, code: PackedByteArray) -> bool:
	# Keep the doorway aligned with the initial robot heading (-Z).
	district.space = TerrainSpace.new()
	district.publication.clear()
	district.transforms[0] = Transform3D.IDENTITY
	if not district.publish(1):
		return false
	var space: TerrainSpace = district.space
	var target := Rect2(5.8,-3.0,.4,.4)
	if not space.add_resource(20,target,.5,2,1,3.2-base):
		return false
	if not space.add_resource(21,target,.5,1,1,base):
		return false
	var error := space.add_program(1,code,Vector2(6,-1.6),true,base)
	if not error.is_empty():
		push_error(error)
		return false
	for i in 1200:
		space.step_programs()
		var row: Dictionary = space.snapshots()[0]
		if not row.error.is_empty() or not is_equal_approx(row.y,base) or row.held == 20:
			push_error(str(row))
			return false
		if row.finished:
			var visible := {}
			for item in space.yard_shapes():
				visible[item.id] = item.visible
			print("base=",base," delivered=",row.delivered," remaining=",visible)
			return row.delivered == 1 and visible.get(20) == true and visible.get(21) == false
	return false

func _initialize():
	var district := District.new()
	var code := FileAccess.get_file_as_bytes("res://build/native/collect.wasm")
	var ok := district.prepare(1) and not code.is_empty()
	for base in [0.0,3.2]:
		ok = ok and check(district,base,code)
	district.cam.free()
	district.label.free()
	district.free()
	quit(0 if ok else 1)
