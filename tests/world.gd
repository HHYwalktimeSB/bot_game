extends SceneTree

func _initialize() -> void:
	var generator = preload("res://world_layout.gd")
	for s in 1000:
		var w = generator.generate(s)
		if w.is_empty() or w != generator.generate(s) or w.roads.size() != w.cities.size() - 1:
			print("Failed ", s)
			quit(1)
			return
		var home: Dictionary = w.cities[w.starter]
		assert(home.starter and home.tier == "small" and home.resources > 1 and home.enemies < 1)
		for city in w.cities:
			assert(city.starter == (city.pos == home.pos))
			if not city.starter:
				assert(city.danger > home.danger)
			for other in w.cities:
				if city.tier != other.tier and city.radius > other.radius:
					assert(city.danger > other.danger)
		for edge in w.roads:
			var distance = w.cities[edge.x].pos.distance_to(w.cities[edge.y].pos)
			assert(edge.x < edge.y and distance >= 1000 and distance <= 3000)
		assert(w.area >= 0.05 and w.area <= 0.15)
	print("1000 worlds passed")
	quit()
