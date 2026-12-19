extends SceneTree
const Stream = preload("res://chunk_physics.gd")

class BrokenStream extends Stream:
	func generate_cell(cell: Vector2i) -> Dictionary:
		var plan := {"id":Vector3i(0,0,0), "footprint":Rect2(-1,-1,2,2), "size":Vector3(2,3,2)}
		if cell.x == 1:
			return {"state":null, "buildings":[]}
		if cell.x == 2:
			plan.size.y = 10
		return {"state":{}, "buildings":[plan]}

func rollback() -> bool:
	var stream := BrokenStream.new()
	stream.side = 192
	stream.size_m = 64
	var geo := preload("res://city_geometry.gd").new(stream)
	var result := geo.cast(Vector2(-40,0), Vector2(20,0))
	var ok: bool = result.status == "Failed" and geo.loaded.is_empty() and geo.buildings.is_empty()
	ok = ok and geo.ensure_cell(Vector2i.ZERO) and not geo.ensure_cell(Vector2i(2,0))
	ok = ok and geo.loaded.size() == 1 and geo.world.nearby(Vector2.ZERO,0,0).size() == 1
	stream.free()
	return ok

func _initialize() -> void:
	var stream := preload("res://chunk_physics.gd").new()
	var ok := stream.configure_world(42, "res://build/native-city") and verify(stream) and rollback()
	stream.free()
	print("City geometry ", ok)
	quit(0 if ok else 1)

func verify(stream: Stream) -> bool:
	var geo := preload("res://city_geometry.gd").new(stream)
	if geo.cast(Vector2.ZERO, Vector2(stream.side, 0)).ready:
		return false
	var center: Vector2 = stream.city_layout.districts[stream.city_layout.starter].center
	var home := stream.cell_at(Vector3(center.x,0,center.y))
	for x in range(-2,3):
		for z in range(-2,3):
			var cell := home + Vector2i(x,z)
			for plan in stream.generate_cell(cell).buildings:
				var box: Rect2 = plan.footprint
				if box == plan.part:
					continue
				var mid := box.get_center()
				var hit := geo.cast(mid, Vector2.ZERO)
				var result := geo.nearby(mid, box.size.length())
				if not hit.ready or not hit.has("id") or not result.ready:
					return false
				var other := preload("res://city_geometry.gd").new(stream)
				if not other.ensure_cell(cell):
					return false
				var second := other.cast(mid, Vector2.ZERO)
				if geo.buildings[hit.id] != plan.id or second.id != hit.id or Array(result.ids).count(hit.id)!=1:
					return false
				return check_cache(stream, cell, box, hit.id) and stream.active.is_empty()
	return false

func check_cache(stream: Stream, a: Vector2i, box: Rect2, id: int) -> bool:
	var center := box.get_center()
	var b := a
	for corner in [box.position + Vector2.ONE * 0.001, box.end - Vector2.ONE * 0.001]:
		b = stream.cell_at(Vector3(corner.x, 0, corner.y))
		if b != a:
			break
	if a == b:
		return false
	for order in [[a,b], [b,a]]:
		var geo := preload("res://city_geometry.gd").new(stream)
		if not geo.ensure_cell(order[0]) or not geo.ensure_cell(order[0]) or geo.references[id]!=1:
			return false
		if not geo.ensure_cell(order[1]) or geo.references[id]!=2:
			return false
		var h: float = geo.shapes[id].height
		if geo.world.cast(center,Vector2.ZERO,0,0,h+1,h+2).has("id"):
			return false
		if not geo.release_cell(order[0]) or geo.references[id]!=1:
			return false
		if geo.world.cast(center,Vector2.ZERO,0,0).get("id") != id:
			return false
		if not geo.release_cell(order[1]) or geo.world.nearby(center,0,0).has(id):
			return false
		if not geo.ensure_cell(order[1]) or geo.shapes[id].rect != box:
			return false
		geo.high_water = 2
		geo.low_water = 1
		for i in 6:
			geo.nearby(stream.bounds(Vector2i(i,1)).get_center(),1)
		if geo.loaded.size()>2 or geo.references.has(id):
			return false
	var player := preload("res://city_geometry.gd").new(stream)
	var start := Vector3(box.position.x-1.0,0,center.y)
	if not player.spawn_player(start):
		return false
	player.high_water = 1
	player.low_water = 0
	player.nearby(stream.bounds(Vector2i.ZERO).get_center(),1)
	if not player.references.has(id):
		return false
	for i in 40:
		if not player.tick_player(Vector2(3,0)):
			return false
	return absf(player.world.state().feet.x - (box.position.x-.32)) < .001
