extends Node

signal level_changed(cell: Vector2i, previous: int, current: int)
enum Level { OFF, DATA, PRELOAD, WEAK, STRONG }

var size_m: int
var region_size: int
var side: float
var width: int
var active := {}
var sources := {}
var generator := WorldGenerator.new()
var _world: Dictionary
var _seed: int
var _profiles := {}
var _holds: Vector4
var _centers := {}
var _requests := {}
var _dirty := true

func configure(world_seed: int, path := "res://world.cfg") -> bool:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK or not active.is_empty() or not sources.is_empty():
		return false
	size_m = cfg.get_value("chunks", "size_m", 0)
	region_size = cfg.get_value("chunks", "region_size", 0)
	side = cfg.get_value("world", "side_m", 0)
	if size_m <= 0 or region_size <= 0 or side <= 0:
		return false
	width = ceili(side / size_m)
	_holds = cfg.get_value("chunks", "holds", Vector4(-1,-1,-1,-1))
	for role in ["player", "robot"]:
		var rings: Vector4i = cfg.get_value("chunks", role, Vector4i(-1,-1,-1,-1))
		for i in 4:
			if rings[i] < 0 or (i > 0 and rings[i] < rings[i-1]) or _holds[i] < 0:
				return false
		_profiles[role] = rings
	_seed = world_seed
	_world = preload("res://world_layout.gd").generate(_seed, path, generator)
	_dirty = true
	return not _world.is_empty()

# Origin at world center. East and south edges are exclusive.
func cell_at(pos: Vector3) -> Vector2i:
	var shifted := Vector2(pos.x, pos.z) + Vector2.ONE * side / 2
	if shifted.x < 0 or shifted.y < 0 or shifted.x >= side or shifted.y >= side:
		return Vector2i(-1, -1)
	return Vector2i((shifted / size_m).floor())

func bounds(cell: Vector2i) -> Rect2:
	var start := Vector2(cell * size_m) - Vector2.ONE * side / 2
	return Rect2(start, Vector2.ONE * size_m).intersection(Rect2(-Vector2.ONE * side / 2, Vector2.ONE * side))

func generate_cell(cell: Vector2i) -> Dictionary:
	if not Rect2i(0, 0, width, width).has_point(cell):
		return {}
	var rect := bounds(cell)
	var roads := []
	var cities := []
	for i in _world.cities.size():
		var city: Dictionary = _world.cities[i]
		var closest: Vector2 = city.pos.clamp(rect.position, rect.end)
		if closest.distance_to(city.pos) <= city.outer:
			cities.append(i)
	for i in _world.roads.size():
		if generator.road_intersects(i, rect):
			roads.append(_world.roads[i])
	return {"seed": hash([_seed, cell]), "region": cell / region_size,
		"bounds": rect, "cities": cities, "roads": roads}

func track(body: Node3D, role: String) -> void:
	assert(_profiles.has(role))
	sources[body] = _profiles[role]
	_dirty = true

func untrack(body: Node3D) -> void:
	sources.erase(body)
	_dirty = true

func _process(_delta: float) -> void:
	refresh(Time.get_ticks_msec() * 0.001)

func refresh(now: float) -> void:
	var centers := {}
	for body in sources.keys():
		if not is_instance_valid(body):
			sources.erase(body)
		elif body.is_inside_tree():
			centers[body] = cell_at(body.global_position)
	if _dirty or centers != _centers:
		_centers = centers
		_dirty = false
		_merge_requests()
	for cell in active.keys():
		var entry: Dictionary = active[cell]
		var target: int = _requests.get(cell, Level.OFF)
		var previous: int = entry.level
		if target >= previous:
			entry.level = target
			entry.since = -1.0
		else:
			if entry.since < 0:
				entry.since = now
			while entry.level > target:
				var delay := _holds[4 - int(entry.level)]
				if now < entry.since + delay:
					break
				entry.since += delay
				entry.level -= 1
			if entry.level == target:
				entry.since = -1.0
		if entry.level == Level.OFF:
			active.erase(cell)
		if entry.level != previous:
			level_changed.emit(cell, previous, entry.level)

func _merge_requests() -> void:
	_requests.clear()
	for body in _centers:
		var center: Vector2i = _centers[body]
		if center.x < 0:
			continue
		var rings: Vector4i = sources[body]
		for x in range(maxi(0, center.x-rings.w), mini(width, center.x+rings.w+1)):
			for z in range(maxi(0, center.y-rings.w), mini(width, center.y+rings.w+1)):
				var cell := Vector2i(x,z)
				var distance := maxi(absi(x-center.x), absi(z-center.y))
				var level := Level.STRONG
				while distance > rings[4-level]:
					level -= 1
				_request(cell, level)

func _request(cell: Vector2i, level: int) -> void:
	_requests[cell] = maxi(level, _requests.get(cell, Level.OFF))
	if not active.has(cell):
		active[cell] = {"level": Level.OFF, "since": -1.0, "data": generate_cell(cell)}
