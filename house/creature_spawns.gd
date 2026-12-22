extends RefCounted

# World generation never publishes distant collision cells. Query the same
# lot metadata and edited footprints used by StreamHousing.
var stream
var rng := RandomNumberGenerator.new()
var weights := PackedFloat64Array()
var occupied := {}
var edits := []

func _init(source) -> void:
	stream = source
	rng.seed = stream._seed
	var total := 0.
	for district in stream.city_layout.districts:
		var city: Dictionary = district.profile
		total += city.radius*city.radius*city.enemies*city.danger
		weights.append(total)
	for plan in stream.edits.changes.values():
		if not plan.is_empty(): edits.append(plan.footprint)

func reserve(p: Vector2) -> bool:
	var key := Vector2i(p.floor())
	for x in range(key.x-1,key.x+2):
		for z in range(key.y-1,key.y+2):
			var neighbor := Vector2i(x,z)
			if occupied.has(neighbor) and occupied[neighbor].distance_squared_to(p)<1.: return false
	if occupied.has(key): return false
	occupied[key] = p
	return true

func clear(p: Vector2) -> bool:
	for rect: Rect2 in edits:
		if rect.grow(.5).has_point(p): return false
	for lot in stream.city_layout.generator.buildings(Rect2(p,Vector2.ZERO).grow(5.)):
		if stream.edits.changes.has(lot.id): continue
		var area: Rect2 = lot.footprint
		if stream.housing.eligible(lot,stream.edits):
			area = Rect2(Vector2(lot.origin.x,lot.origin.z)-Vector2(4.1,4.1),Vector2(8.2,8.2))
		if area.grow(.5).has_point(p): return false
	return reserve(p)

func next(home: Vector2) -> Vector2:
	var urban: bool = rng.randf()<stream._world.enemy_share
	for attempt in 128:
		var p: Vector2
		if urban:
			var i := weights.bsearch(rng.randf()*weights[-1])
			var district: Dictionary = stream.city_layout.districts[i]
			var street: Dictionary = district.streets[rng.randi_range(0,district.streets.size()-1)]
			p = street.a.lerp(street.b,rng.randf())
			p += (street.b-street.a).normalized().orthogonal()*rng.randf_range(-1.,1.)*street.width*.35
		else:
			p = Vector2(rng.randf()-.5,rng.randf()-.5)*(stream.side-16.)
			var inside := false
			for district in stream.city_layout.districts:
				if p.distance_to(district.center)<district.profile.outer:
					inside = true
					break
			if inside: continue
		if p.distance_to(home)<18. or not clear(p): continue
		return p
	return Vector2.INF
