extends RefCounted

static func generate(world_seed: int, path := "res://world.cfg", generator := WorldGenerator.new()) -> Dictionary:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return {}
	var tiers := ["large","medium","small"]
	var settings := {
		"side": cfg.get_value("world","side_m"),
		"fringe": cfg.get_value("world","suburb_m"),
		"attempts": cfg.get_value("world","attempts"),
		"spacing": cfg.get_value("world","neighbor_m"),
		"band": cfg.get_value("world","urban_area"),
		"width": cfg.get_value("city","highway_width_m",10.0),
		"clearance": cfg.get_value("city","clearance_m",2.0),
		"share": cfg.get_value("city","primary_share",0.45),
		"airport": cfg.get_value("city","airport_lots",Vector2i(6,2)),
		"mine": cfg.get_value("city","mine_lots",Vector2i(3,3)),
		"counts": tiers.map(func(t): return cfg.get_value(t,"count")),
		"diameters": tiers.map(func(t): return cfg.get_value(t,"diameter_m")),
	}
	var world: Dictionary = generator.generate(world_seed,settings)
	if world.is_empty():
		return {}
	for i in world.cities.size():
		var city: Dictionary = world.cities[i]
		city.starter = i == world.starter
		city.danger = cfg.get_value("balance", "starter_danger" if city.starter else city.tier+"_danger")
		city.resources = cfg.get_value("balance","starter_resources") if city.starter else 1.0
		city.enemies = cfg.get_value("balance","starter_enemies") if city.starter else 1.0
	world.building_share = cfg.get_value("world","urban_buildings")
	world.enemy_share = cfg.get_value("world","urban_enemies")
	return world
